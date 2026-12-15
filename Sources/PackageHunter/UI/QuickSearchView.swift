import AppKit
import SwiftData
import SwiftUI

/// The menu-bar quick-search panel (S-037): type, arrow to a result,
/// Return jumps to it in the main window. Lives in a nonactivating
/// panel owned by the app delegate; the other app stays front until
/// a result is opened.
struct QuickSearchView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]
    @State private var query = ""
    @State private var selectedUUID: UUID?
    @FocusState private var searchFocused: Bool

    private var results: [DiscoveredApp] {
        model.quickSearchResults(query: query, among: apps)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search apps and packages", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onKeyPress(.downArrow) { moveSelection(by: 1); return .handled }
                    .onKeyPress(.upArrow) { moveSelection(by: -1); return .handled }
                    .onKeyPress(.return) { openSelected(); return .handled }
                    .onKeyPress(.escape) { model.closeQuickSearch(); return .handled }
            }
            .padding(Space.md)
            Divider()
            if results.isEmpty {
                Text("No results for “\(query)”")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.md)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(results) { app in
                            resultRow(app)
                        }
                    }
                    .padding(Space.sm)
                }
            }
            Divider()
            HStack(spacing: Space.md) {
                Button("Open PackageHunter") { model.openMainWindowFromQuickSearch() }
                Spacer()
                Button("Quit PackageHunter") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .padding(Space.md)
        }
        .frame(width: 360)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .onAppear {
            // The panel (and this view's state) survives hiding, so
            // every opening starts from a clean search.
            query = ""
            searchFocused = true
            selectedUUID = results.first?.uuid
        }
        .onChange(of: query) { selectedUUID = results.first?.uuid }
    }

    private func resultRow(_ app: DiscoveredApp) -> some View {
        Button { model.openQuickSearchResult(app) } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: app.symbol)
                    .foregroundStyle(Palette.accentText)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(app.name)
                    Text(subtitle(app))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.sm)
                if app.isStarred {
                    Image(systemName: "star.fill")
                        .foregroundStyle(Palette.accentText)
                }
            }
            .padding(Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(app.uuid == selectedUUID ? Palette.accent.opacity(0.15) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(app.name), \(app.appKind.label)\(app.isCore ? ", Core" : "")\(app.updateAvailable ? ", Update Available" : "")")
    }

    private func subtitle(_ app: DiscoveredApp) -> String {
        var parts = [app.appKind.label]
        if app.isCore { parts.append("Core") }
        if app.updateAvailable { parts.append("Update Available") }
        if app.version != "—" { parts.append(app.version) }
        return parts.joined(separator: " · ")
    }

    private func moveSelection(by delta: Int) {
        guard !results.isEmpty else { return }
        let current = results.firstIndex(where: { $0.uuid == selectedUUID }) ?? 0
        let next = min(max(current + delta, 0), results.count - 1)
        selectedUUID = results[next].uuid
    }

    private func openSelected() {
        guard let selectedUUID, let app = results.first(where: { $0.uuid == selectedUUID }) else { return }
        model.openQuickSearchResult(app)
    }
}
