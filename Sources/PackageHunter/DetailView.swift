import AppKit
import PackageHunterKit
import SwiftData
import SwiftUI

/// The one update state a package is in, driving the header's
/// primary slot (S-049). Exactly one case renders at a time.
enum UpdateState: Equatable {
    case unknown
    case checking
    case upToDate(checkedAt: Date)
    case updateAvailable(latest: String)
    case updating(progress: Double?)
    case failed(message: String)

    /// Derive the state from the stored row and live operation state.
    static func resolve(app: DiscoveredApp, model: AppModel) -> UpdateState {
        if model.updatingUUID == app.uuid {
            return .updating(progress: nil)
        }
        if let failure = model.updateFailure, failure.uuid == app.uuid {
            return .failed(message: shortMessage(failure.message))
        }
        if model.isCheckingUpdates,
           model.checkingUpdateUUID == nil || model.checkingUpdateUUID == app.uuid {
            return .checking
        }
        // Only promise an update the app can actually run (S-054):
        // a pinned brew formula is outdated but must never show a
        // button that no-ops behind the canUpdate guard.
        if app.isOutdated && model.canUpdate(app) {
            return .updateAvailable(latest: app.latestVersion)
        }
        if !app.isOutdated,
           (app.appKind == .npm || app.appKind == .bun || app.appKind == .rust || app.appKind == .python || app.appKind == .brew), let checkedAt = app.lastCheckedAt {
            return .upToDate(checkedAt: checkedAt)
        }
        return .unknown
    }

    /// The failure's first line — the rest lives in the log.
    static func shortMessage(_ text: String) -> String {
        text.components(separatedBy: "\n").first { !$0.isEmpty } ?? text
    }
}

/// The header's primary slot: exactly one control (or status) for
/// the package's update state (S-049). Never a disabled button.
struct UpdatePrimarySlot: View {
    let state: UpdateState
    var allowsCheck = true
    var allowsGitUpdate = false
    var onUpdate: () -> Void = {}
    var onCheck: () -> Void = {}
    var onRefresh: () -> Void = {}
    var onRetry: () -> Void = {}
    var onCancel: () -> Void = {}
    var onShowLog: () -> Void = {}

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    var body: some View {
        switch state {
        case .unknown:
            if allowsGitUpdate {
                Button(action: onUpdate) {
                    Label("Update", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Update")
            } else if allowsCheck {
                Button(action: onCheck) {
                    Label("Check for Updates", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Check for Updates")
            }
        case .checking:
            HStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                Text("Checking…")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Checking for updates")
        case .upToDate(let checkedAt):
            let relative = Self.relativeFormatter.localizedString(for: checkedAt, relativeTo: .now)
            HStack(spacing: Space.xs) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Up to date")
                Text("· Checked \(relative)")
                    .foregroundStyle(.secondary)
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.borderless)
                .help("Check again")
                .accessibilityLabel("Check again")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Up to date, checked \(relative)")
        case .updateAvailable(let latest):
            Button(action: onUpdate) {
                Label(latest.isEmpty ? "Update" : "Update to \(latest)", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(latest.isEmpty ? "Update" : "Update to \(latest)")
        case .updating:
            HStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                Text("Updating…")
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
                Button("Show Log", action: onShowLog)
                    .buttonStyle(.borderless)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Updating")
        case .failed(let message):
            HStack(spacing: Space.sm) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .lineLimit(1)
                Button("Retry", action: onRetry)
                    .buttonStyle(.bordered)
                Button("View Log", action: onShowLog)
                    .buttonStyle(.borderless)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Update failed: \(message)")
        }
    }
}

#Preview("Unknown") {
    UpdatePrimarySlot(state: .unknown).padding()
}
#Preview("Git update") {
    UpdatePrimarySlot(state: .unknown, allowsCheck: false, allowsGitUpdate: true).padding()
}
#Preview("Checking") {
    UpdatePrimarySlot(state: .checking).padding()
}
#Preview("Up to date") {
    UpdatePrimarySlot(state: .upToDate(checkedAt: Date.now.addingTimeInterval(-180))).padding()
}
#Preview("Update available") {
    UpdatePrimarySlot(state: .updateAvailable(latest: "4.2.0")).padding()
}
#Preview("Updating") {
    UpdatePrimarySlot(state: .updating(progress: nil)).padding()
}
#Preview("Failed") {
    UpdatePrimarySlot(state: .failed(message: "Couldn't update ada-url.")).padding()
}

struct AppDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]
    /// Which field value was just click-copied, for its checkmark
    /// feedback (S-046).
    @State private var copiedField: String?
    /// "Technical Details" starts collapsed (S-046).
    @State private var technicalExpanded = false
    /// The operation log starts collapsed (S-047).
    @State private var operationLogExpanded = false
    /// The summary clamps to 3 lines until expanded (S-055).
    @State private var summaryExpanded = false

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private var quickAnimation: Animation? { reduceMotion ? nil : Motion.quick }

    var body: some View {
        let selectedApps = model.selectedApps(among: apps)
        return Group {
        if selectedApps.count > 1 {
            batchDetail(selectedApps)
        } else if let app = apps.first(where: { $0.uuid == model.selection }) {
            let dependents = model.usedBy(app, among: apps)
            // Stored summaries are cleaned on launch (S-055); this
            // keeps the detail pane plain even for a row inserted
            // by any path that missed ingestion cleaning.
            let displaySummary = SummaryExtractor.plainText(app.summary)
            // The Node that runs this package (S-056/S-057): the
            // sibling node in its manager's bin folder.
            let activeNode = (app.appKind == .npm || app.appKind == .bun)
                ? NodeRuntime.activeVersion(commandFolder: app.sourceFolder) : nil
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
                        // Identity badges (S-056): version, source,
                        // and the active Node, at a glance.
                        FlowLayout(spacing: Space.xs, lineSpacing: Space.xs) {
                            if app.version != "—" { titleBadge(app.version) }
                            titleBadge(app.appKind.label)
                            if let activeNode { titleBadge("Node \(activeNode)") }
                        }
                        .accessibilityElement(children: .combine)
                        // Core safety callout (S-054): at the top of
                        // the card, above the actions it explains.
                        if let coreMessage = model.coreMessage(for: app) {
                            Label(coreMessage, systemImage: "shield")
                                .font(.callout)
                                .foregroundStyle(Palette.accentText)
                                .padding(Space.sm)
                                .background(Palette.accent.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(coreMessage)
                        }
                        if model.summaryLoadingUUID == app.uuid {
                            HStack(spacing: Space.sm) {
                                ProgressView().controlSize(.small)
                                Text("Loading summary…")
                                    .foregroundStyle(.secondary)
                            }
                        } else if !displaySummary.isEmpty {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text(displaySummary)
                                    .lineLimit(summaryExpanded ? nil : 3)
                                    .textSelection(.enabled)
                                // Only offer the toggle when the text
                                // can actually truncate (S-055).
                                if displaySummary.count > 180 {
                                    Button(summaryExpanded ? "Show less" : "Show more") {
                                        summaryExpanded.toggle()
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.caption)
                                    .foregroundStyle(Palette.accentText)
                                    .accessibilityLabel(summaryExpanded ? "Show less" : "Show more")
                                }
                            }
                        }
                        actionBar(app)
                        pinningPreparingRow(app)
                        operationLogView(for: app)
                        if let failure = model.removeFailure, failure.uuid == app.uuid {
                            Label(failure.message, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                // Useful fields first (S-046): version/checked, links,
                // license, tap, install info, size, badges.
                Section {
                    LabeledContent("Version") {
                        HStack(spacing: Space.sm) {
                            Text(app.isOutdated && !app.latestVersion.isEmpty
                                ? "\(app.version) → \(app.latestVersion)" : app.version)
                                .textSelection(.enabled)
                            if app.isOutdated,
                               let bump = VersionBump.between(installed: app.version, latest: app.latestVersion) {
                                titleBadge(bump.rawValue, accent: true)
                            }
                        }
                    }
                    if !app.latestVersion.isEmpty {
                        LabeledContent("Latest") {
                            Text(app.latestVersion).textSelection(.enabled)
                        }
                    }
                    if app.appKind == .python && app.formula.isEmpty {
                        // Interpreter rows (S-061): the provider
                        // whose folder holds this install.
                        LabeledContent("Provider") {
                            Text(pythonProvider(app.sourceFolder)).textSelection(.enabled)
                        }
                    }
                    // Links as labeled buttons (S-057), not raw URLs.
                    let homepageLink: String? = (!app.homepage.isEmpty
                        && !(app.appKind == .swiftPackage && app.homepage == app.repositoryURL))
                        ? app.homepage : nil
                    let releaseLink: String? = (app.appKind == .npm || app.appKind == .bun || app.appKind == .rust || app.appKind == .python)
                        ? FolderScanner.releaseNotesURL(repository: app.repositoryURL) : nil
                    let repositoryLink: String? = {
                        if app.appKind == .npm || app.appKind == .bun || app.appKind == .rust || app.appKind == .python {
                            return (!app.repositoryURL.isEmpty && app.repositoryURL != app.homepage
                                && releaseLink == nil) ? app.repositoryURL : nil
                        }
                        if app.appKind == .swiftPackage {
                            let repo = app.repositoryURL.isEmpty ? app.homepage : app.repositoryURL
                            return repo.isEmpty ? nil : repo
                        }
                        return nil
                    }()
                    if homepageLink != nil || releaseLink != nil || repositoryLink != nil {
                        FlowLayout(spacing: Space.md, lineSpacing: Space.xs) {
                            if let homepageLink { linkButton("Homepage", url: homepageLink) }
                            if let releaseLink {
                                linkButton("Release Notes", url: releaseLink)
                            } else if let repositoryLink {
                                linkButton("Repository", url: repositoryLink)
                            }
                        }
                    }
                    if !app.license.isEmpty {
                        LabeledContent("License") {
                            Text(app.license).textSelection(.enabled)
                        }
                    }
                    if !app.tap.isEmpty {
                        LabeledContent("Tap") {
                            Text(app.tap).textSelection(.enabled)
                        }
                    }
                    if let installedAt = app.installedAt {
                        LabeledContent("Installed") {
                            Text(installedAt.formatted(date: .abbreviated, time: .shortened))
                                .textSelection(.enabled)
                        }
                    }
                    if app.appKind == .brew && app.brewDepsFetched {
                        LabeledContent("Installed As") {
                            Text(app.installedOnRequest ? "On request" : "Dependency")
                                .textSelection(.enabled)
                                .help(app.installedOnRequest
                                      ? "You asked Homebrew to install this package"
                                      : "Installed because another package needs it")
                        }
                    }
                    LabeledContent("Size on Disk") {
                        if app.sizeBytes > 0 {
                            Text(ByteCountFormatter.string(fromByteCount: app.sizeBytes, countStyle: .file))
                                .textSelection(.enabled)
                        } else {
                            Text("—").help("Size couldn't be read")
                        }
                    }
                    if !app.runtimeRequirement.isEmpty {
                        if let nodeRequirement = NodeRuntime.nodeRequirement(in: app.runtimeRequirement) {
                            LabeledContent("Requires Node") {
                                // Inline when wide; stacked (verdict
                                // under the range) when the pane is
                                // too narrow to hold both (S-059).
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: Space.sm) {
                                        Text(nodeRequirement).textSelection(.enabled)
                                        nodeCheck(app, requirement: nodeRequirement)
                                    }
                                    VStack(alignment: .trailing, spacing: Space.xs) {
                                        Text(nodeRequirement).textSelection(.enabled)
                                        nodeCheck(app, requirement: nodeRequirement)
                                    }
                                }
                            }
                        } else {
                            LabeledContent("Needs") {
                                Text(app.runtimeRequirement).textSelection(.enabled)
                            }
                        }
                    }
                    if !app.executablePaths.isEmpty {
                        let names = app.executablePaths
                            .map { ($0 as NSString).lastPathComponent }
                            .joined(separator: ", ")
                        LabeledContent("Installed Executables") {
                            Text(names)
                                .lineLimit(3)
                                .textSelection(.enabled)
                        }
                    }
                    if !app.service.isEmpty {
                        LabeledContent("Service") {
                            Text(app.service).textSelection(.enabled)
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
                // One compact Dependencies section (S-058): each
                // group appears only when it has content; both
                // empty is a single line, not two empty cards.
                Section("Dependencies") {
                    if model.brewDepsLoadingUUID == app.uuid {
                        HStack(spacing: Space.sm) {
                            ProgressView().controlSize(.small)
                            Text("Loading dependencies…")
                                .foregroundStyle(.secondary)
                        }
                    } else if app.dependencyTree.isEmpty && dependents.isEmpty {
                        Text("No dependencies, and nothing else depends on this")
                            .foregroundStyle(.secondary)
                    } else {
                        if !app.dependencyTree.isEmpty {
                            Text("Depends On")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            dependencyRows(app.dependencyTree, depth: 0)
                        }
                        if !dependents.isEmpty {
                            Text("Used By")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, app.dependencyTree.isEmpty ? 0 : Space.sm)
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
                }
                Section {
                    DisclosureGroup(isExpanded: $technicalExpanded) {
                        // Copy affordances stay only on Path and
                        // Source Folder — the values you'd paste into
                        // a terminal (user-directed, S-046 follow-up).
                        LabeledContent("Kind") {
                            Text(app.appKind.label).textSelection(.enabled)
                        }
                        LabeledContent("Path") {
                            copyable(app.path, key: fieldKey("path", app))
                        }
                        LabeledContent("Source Folder") {
                            HStack(spacing: Space.xs) {
                                Button { model.sourceFolderFilter = app.sourceFolder } label: {
                                    Text(app.sourceFolder)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .buttonStyle(.plain)
                                .help("Show only apps from this folder")
                                .accessibilityLabel("Show only apps from this folder")
                                Button {
                                    copyField(app.sourceFolder, key: fieldKey("sourceFolder", app))
                                } label: {
                                    let copied = copiedField == fieldKey("sourceFolder", app)
                                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                        .font(.caption)
                                        .foregroundStyle(copied ? Palette.accentText : .secondary)
                                        .opacity(copied ? 1 : 0.45)
                                }
                                .buttonStyle(.borderless)
                                .help(copiedField == fieldKey("sourceFolder", app) ? "Copied" : "Copy source folder")
                                .accessibilityLabel("Copy source folder")
                            }
                        }
                        LabeledContent("Entry Type") {
                            Text(app.entryKind.label).textSelection(.enabled)
                        }
                        if app.entryKind == .symlink {
                            LabeledContent("Symlink Target") {
                                Text(app.symlinkTarget).textSelection(.enabled)
                            }
                        }
                        if app.isBrokenSymlink {
                            Label("Symlink target is missing", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if (app.appKind == .brew || app.appKind == .rust || app.appKind == .python) && !app.formula.isEmpty && app.formula != app.name {
                            LabeledContent(app.appKind == .rust ? "Crate" : (app.appKind == .python ? "Tool" : (app.isCask ? "Cask" : "Formula"))) {
                                Text(app.formula).textSelection(.enabled)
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
                operationLogExpanded = false
                summaryExpanded = false
                copiedField = nil
                model.requestBrewSummary(app)
            }
            .overlay(alignment: .bottom) { toastOverlay }
            .gridArea("detail")
        } else {
            ContentUnavailableView("No Selection", systemImage: "sidebar.right")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        }
        // Ask AI panel (S-066/S-067): a trailing overlay panel
        // over the detail column. SwiftUI's inspector column
        // ignored every width we gave it (column-width
        // preference and content frame alike — verified live),
        // while the overlay's width is exact and its leading
        // drag handle resizes it deterministically. Narrow
        // windows get the same pane as a sheet (ContentView).
        .overlay(alignment: .trailing) {
            if model.aiInspectorPresented && model.windowWidth >= 1180 {
                AskAIPane()
                    .frame(width: CGFloat(min(model.aiPanelWidth,
                                              max(300, Double(model.windowWidth) - 600))))
                    .background(Color(nsColor: .controlBackgroundColor))
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 1)
                    }
                    .shadow(color: .black.opacity(0.25), radius: 12, x: -4)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : Motion.quick, value: model.aiInspectorPresented)
    }

    // MARK: - Actions, progress, and batch panel (S-047)

    private func isOperating(on app: DiscoveredApp) -> Bool {
        model.updatingUUID == app.uuid || model.removingUUID == app.uuid
            || model.pinningUUID == app.uuid || model.preparingRemoveUUID == app.uuid
            || (model.isCheckingUpdates
                && (model.checkingUpdateUUID == nil || model.checkingUpdateUUID == app.uuid))
    }

    /// Progress for the operations the primary slot doesn't own:
    /// pinning a formula and fetching removal dependents (S-049).
    @ViewBuilder
    private func pinningPreparingRow(_ app: DiscoveredApp) -> some View {
        if model.pinningUUID == app.uuid {
            operationProgress(title: app.isPinned ? "Unpinning \(app.name)…" : "Pinning \(app.name)…") {
                model.cancelPin()
            }
        } else if model.preparingRemoveUUID == app.uuid {
            operationProgress(title: "Checking dependents…") { model.cancelRemovePrep() }
        }
    }

    /// The header action bar (S-049): one non-wrapping row —
    /// primary update slot, Reveal, overflow, divider, trash.
    /// ViewThatFits folds Reveal into the overflow on narrow widths.
    @ViewBuilder
    private func actionBar(_ app: DiscoveredApp) -> some View {
        let state = UpdateState.resolve(app: app, model: model)
        let removing = model.removingUUID == app.uuid
        let canRemove = PackageAction.remove.isAvailable(for: app, model: model)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.sm) {
                if removing {
                    removingSlot
                } else {
                    primarySlot(app, state: state)
                }
                Spacer(minLength: Space.sm)
                revealButton(app)
                overflowMenu(app, includesReveal: false)
                if canRemove {
                    Divider().frame(height: Space.xl)
                    trashButton(app)
                }
            }
            HStack(spacing: Space.sm) {
                if removing {
                    removingSlot
                } else {
                    primarySlot(app, state: state)
                }
                Spacer(minLength: Space.sm)
                overflowMenu(app, includesReveal: true)
                if canRemove {
                    Divider().frame(height: Space.xl)
                    trashButton(app)
                }
            }
        }
    }

    private var removingSlot: some View {
        HStack(spacing: Space.sm) {
            ProgressView().controlSize(.small)
            Text("Removing…")
            Button("Cancel") { model.cancelRemove() }
                .buttonStyle(.bordered)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Removing")
    }

    private func primarySlot(_ app: DiscoveredApp, state: UpdateState) -> some View {
        UpdatePrimarySlot(
            state: state,
            allowsCheck: app.appKind == .npm || app.appKind == .bun
                || (app.appKind == .rust && !app.formula.isEmpty)
                || (app.appKind == .python && !app.formula.isEmpty),
            allowsGitUpdate: app.appKind == .swiftPackage && app.isGitRepo,
            onUpdate: { PackageAction.update.perform(for: app, model: model) },
            onCheck: { PackageAction.check.perform(for: app, model: model) },
            onRefresh: { refreshUpdateCheck(app) },
            onRetry: { PackageAction.update.perform(for: app, model: model) },
            onCancel: { model.cancelUpdate() },
            onShowLog: { operationLogExpanded = true })
    }

    /// The up-to-date slot's refresh: re-ask the registry (npm), or
    /// rebuild from brew's installed list (Homebrew).
    private func refreshUpdateCheck(_ app: DiscoveredApp) {
        switch app.appKind {
        case .npm, .bun, .rust, .python:
            PackageAction.check.perform(for: app, model: model)
        case .brew:
            model.scanNow()
        default:
            break
        }
    }

    private func revealButton(_ app: DiscoveredApp) -> some View {
        Button {
            PackageAction.reveal.perform(for: app, model: model)
        } label: {
            Image(systemName: "folder")
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.borderless)
        .help(PackageAction.reveal.help(for: app))
        .accessibilityLabel(PackageAction.reveal.title(for: app))
    }

    private func overflowMenu(_ app: DiscoveredApp, includesReveal: Bool) -> some View {
        Menu {
            PackageAction.overflowItems(for: app, model: model, includesReveal: includesReveal)
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(width: 28, height: 28)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("More actions")
        .accessibilityLabel("More actions")
    }

    private func trashButton(_ app: DiscoveredApp) -> some View {
        Button(role: .destructive) {
            PackageAction.remove.perform(for: app, model: model)
        } label: {
            Image(systemName: "trash")
                .frame(width: 28, height: 28)
                .foregroundStyle(.red)
        }
        .buttonStyle(.borderless)
        .help(PackageAction.remove.help(for: app))
        .accessibilityLabel("Remove \(app.name)")
    }

    @ViewBuilder
    private func operationProgress(title: String, cancel: @escaping () -> Void) -> some View {
        HStack(spacing: Space.sm) {
            ProgressView().controlSize(.small)
            Text(title)
            Spacer(minLength: Space.sm)
            Button("Cancel") { cancel() }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func operationLogView(for app: DiscoveredApp) -> some View {
        if let log = model.operationLog, log.uuid == app.uuid {
            DisclosureGroup(isExpanded: $operationLogExpanded) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if !log.command.isEmpty {
                        Text(log.command)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    Text(log.output.isEmpty ? "No output yet…" : log.output)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label(log.title.isEmpty ? "Operation Output" : "Output — \(log.title)", systemImage: "terminal")
            }
        }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if let toast = model.operationToast {
            HStack(spacing: Space.sm) {
                Image(systemName: toast.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(toast.isSuccess ? Palette.accentText : .red)
                Text(toast.message)
                    .font(.callout)
                    .lineLimit(3)
                Button { model.dismissOperationToast() } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
            }
            .padding(Space.md)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .shadow(radius: Space.sm)
            .padding(Space.md)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(toast.message)
        }
    }

    /// The batch panel shown when several rows are selected (S-047):
    /// who they are, what can be done to the eligible subset, and
    /// their confirmations, progress, log, and failures.
    @ViewBuilder
    private func batchDetail(_ selected: [DiscoveredApp]) -> some View {
        @Bindable var model = model
        let updatable = model.updatableSelectedApps(among: apps)
        let removable = model.removableSelectedApps(among: apps)
        let totalSize = selected.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let batchBusy = model.isUpdatingAll || model.isBatchRemoving || model.preparingBatchRemove
        Form {
            Section {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text("\(selected.count) packages selected")
                        .font(.title3.weight(.bold))
                    Text("\(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)) total")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(selected) { app in
                    HStack(spacing: Space.sm) {
                        AppIcon(app: app, size: 20)
                        Text(app.name).lineLimit(1)
                        Spacer(minLength: Space.sm)
                        if app.isOutdated {
                            Text("\(app.version) → \(app.latestVersion)")
                                .foregroundStyle(Palette.accentText)
                                .fontWeight(.semibold)
                        } else if app.version != "—" {
                            Text(app.version)
                                .foregroundStyle(.secondary)
                        }
                        Text(app.appKind.label)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("\(app.name), \(app.appKind.label)")
                }
            }
            Section {
                VStack(alignment: .leading, spacing: Space.sm) {
                    if model.preparingBatchRemove {
                        operationProgress(title: "Checking dependents…") { model.cancelBatchRemovePrep() }
                    } else if model.isUpdatingAll {
                        HStack(spacing: Space.sm) {
                            ProgressView().controlSize(.small)
                            Text("Updating selected… \(model.updateAllDoneCount) of \(model.updateAllTotalCount)")
                            Spacer(minLength: Space.sm)
                            Button("Cancel") { model.cancelUpdateAll() }
                        }
                    } else if model.isBatchRemoving {
                        HStack(spacing: Space.sm) {
                            ProgressView().controlSize(.small)
                            Text("Removing selected… \(model.batchRemoveDoneCount) of \(model.batchRemoveTotalCount)")
                            Spacer(minLength: Space.sm)
                            Button("Cancel") { model.cancelBatchRemove() }
                        }
                    }
                    if !batchBusy {
                        FlowLayout(spacing: Space.sm, lineSpacing: Space.sm) {
                            if !updatable.isEmpty {
                                Button {
                                    model.requestBatchUpdateConfirmation(among: apps)
                                } label: {
                                    Label("Update \(updatable.count) Selected", systemImage: "arrow.clockwise")
                                }
                                .buttonStyle(.borderedProminent)
                                .help("Update the selected packages that have updates")
                            }
                            if !removable.isEmpty {
                                Button(role: .destructive) {
                                    model.requestBatchRemoveConfirmation(among: apps)
                                } label: {
                                    Label("Remove \(removable.count) Selected…", systemImage: "trash")
                                        .foregroundStyle(.red)
                                }
                                .foregroundStyle(.red)
                                .help("Remove the selected packages")
                            }
                            Button("Clear Selection") { model.clearSelection() }
                                .buttonStyle(.bordered)
                        }
                    }
                    if let log = model.operationLog, let logUUID = log.uuid,
                       let logApp = selected.first(where: { $0.uuid == logUUID }) {
                        operationLogView(for: logApp)
                    }
                    ForEach(selected) { app in
                        if let failure = model.updateFailure, failure.uuid == app.uuid {
                            Label(failure.message, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        if let failure = model.removeFailure, failure.uuid == app.uuid {
                            Label(failure.message, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .overlay(alignment: .bottom) { toastOverlay }
        .animation(quickAnimation, value: model.operationToast?.id)
        .confirmationDialog(batchUpdateTitle,
                            isPresented: $model.batchUpdateConfirmation, titleVisibility: .visible) {
            Button("Update Selected") { model.confirmBatchUpdate(among: apps) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(batchUpdateMessage(updatable))
        }
        .confirmationDialog(batchRemoveTitle,
                            isPresented: $model.batchRemoveConfirmation, titleVisibility: .visible) {
            Button("Remove Selected", role: .destructive) { model.confirmBatchRemove(among: apps) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(batchRemoveMessage(removable))
        }
        .gridArea("detail")
    }

    private var batchUpdateTitle: String {
        let count = model.batchUpdatePendingUUIDs.count
        return count == 1 ? "Update 1 selected package?" : "Update \(count) selected packages?"
    }

    private var batchRemoveTitle: String {
        let count = model.batchRemovePendingUUIDs.count
        return count == 1 ? "Remove 1 selected package?" : "Remove \(count) selected packages?"
    }

    private func batchUpdateMessage(_ pending: [DiscoveredApp]) -> String {
        "These exact commands will run sequentially:\n\n" + pending.map { app in
            "\(app.name):\n\(model.updateCommandDisplay(for: app) ?? "Couldn't find \(model.managerName(for: app))")"
        }.joined(separator: "\n\n")
    }

    private func batchRemoveMessage(_ pending: [DiscoveredApp]) -> String {
        pending.map { app in
            var lines = ["\(app.name)"]
            let files = model.removalPlan(for: app, among: apps)
            if !files.isEmpty {
                lines.append("Remove:\n" + files.joined(separator: "\n"))
            }
            lines.append("This will run:\n\(model.removalCommandText(for: app))")
            let blockers = app.appKind == .brew && !app.isCask
                ? (model.batchRemoveUsesNames[app.uuid] ?? [])
                : model.usedBy(app, among: apps).map(\.name)
            if !blockers.isEmpty {
                lines.append("Also used by: \(blockers.joined(separator: ", ")). They may stop working.")
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// Which tool manages a Python interpreter install, from
    /// the root it was found under (S-061).
    private func pythonProvider(_ sourceFolder: String) -> String {
        if sourceFolder.contains("/.local/share/uv/") { return "uv" }
        if sourceFolder.contains(".pyenv") { return "pyenv" }
        if sourceFolder.contains("mise") { return "mise" }
        if sourceFolder.contains("asdf") { return "asdf" }
        return "—"
    }

    private func fieldKey(_ name: String, _ app: DiscoveredApp) -> String {
        "\(app.uuid.uuidString)-\(name)"
    }

    /// A small pill badge (S-056): neutral under the title,
    /// accent for the version-bump badge.
    private func titleBadge(_ text: String, accent: Bool = false) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(accent ? Palette.accentText : Color.secondary)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(accent ? Palette.accent.opacity(0.15) : Color.secondary.opacity(0.12),
                        in: Capsule())
    }

    /// A labeled link button (S-057): the destination stays
    /// visible in the help tip instead of as raw-URL text.
    @ViewBuilder
    private func linkButton(_ title: String, url: String) -> some View {
        if let destination = URL(string: url) {
            Link(destination: destination) {
                Label(title, systemImage: "arrow.up.right.square")
            }
            .help(url)
            .accessibilityLabel("\(title): \(url)")
        } else {
            Text(title)
                .foregroundStyle(.secondary)
                .help(url)
        }
    }

    /// The active-Node verdict beside a Requires Node range
    /// (S-057): green check, red cross, or a plain unknown.
    @ViewBuilder
    private func nodeCheck(_ app: DiscoveredApp, requirement: String) -> some View {
        if let active = NodeRuntime.activeVersion(commandFolder: app.sourceFolder) {
            if NodeRuntime.satisfies(requirement: requirement, nodeVersion: active) == true {
                Label("Node \(active)", systemImage: "checkmark.circle.fill")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.green)
                    .help("Active Node \(active) satisfies this requirement")
                    .accessibilityLabel("Active Node \(active) satisfies this requirement")
            } else if NodeRuntime.satisfies(requirement: requirement, nodeVersion: active) == false {
                Label("Node \(active)", systemImage: "xmark.circle.fill")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.red)
                    .help("Active Node \(active) does not satisfy this requirement")
                    .accessibilityLabel("Active Node \(active) does not satisfy this requirement")
            } else {
                Text("Node \(active)")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Active Node \(active)")
            }
        } else {
            Text("Active Node unknown")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Active Node unknown")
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
