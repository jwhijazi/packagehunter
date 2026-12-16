import PackageHunterKit
import SwiftData
import SwiftUI

/// One runnable palette entry: a command or a package jump (S-048).
struct CommandPaletteItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let action: () -> Void
}

/// The ⌘K command palette: autofocused search over app commands and
/// discovered packages, with ↑/↓ + Return keyboard flow. Commands
/// mirror the menus/toolbar; selecting a package lands on its Kind
/// page with it selected, like quick search (S-037/S-048).
struct CommandPaletteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]
    @Binding var isPresented: Bool
    let openSettings: () -> Void

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var focused: Bool

    private var quickAnimation: Animation? { reduceMotion ? nil : Motion.quick }

    private var commandItems: [CommandPaletteItem] {
        let pendingCount = model.pendingUpdates(among: apps).count
        var items: [CommandPaletteItem] = [
            CommandPaletteItem(id: "cmd-refresh", title: "Refresh List",
                               subtitle: "Rescan the known folders", symbol: "arrow.clockwise") {
                model.scanNow()
            },
            CommandPaletteItem(id: "cmd-check", title: "Check for Updates",
                               subtitle: "Ask the npm registry for latest versions", symbol: "arrow.down.circle") {
                model.checkForUpdates()
            },
            CommandPaletteItem(id: "cmd-update-all",
                               title: pendingCount > 0 ? "Update All (\(pendingCount))" : "Update All",
                               subtitle: pendingCount > 0 ? "\(pendingCount) updates pending" : "Nothing pending — check first",
                               symbol: "arrow.down.circle.fill") {
                model.requestUpdateAllConfirmation(among: apps)
            },
            CommandPaletteItem(id: "cmd-view-mode",
                               title: model.listViewMode == .list ? "Show as Table" : "Show as List",
                               subtitle: "Current: \(model.listViewMode.title)", symbol: "tablecells") {
                model.toggleListViewMode()
            },
            CommandPaletteItem(id: "cmd-settings", title: "Settings…",
                               subtitle: "PackageHunter settings", symbol: "gearshape") {
                openSettings()
            },
            CommandPaletteItem(id: "cmd-quick-search", title: "Quick Search",
                               subtitle: "Menu-bar search (⌥⌘F)", symbol: "magnifyingglass") {
                model.quickSearchToggle?()
            },
        ]
        for page in SidebarItem.allCases {
            items.append(CommandPaletteItem(
                id: "cmd-page-\(page.rawValue)", title: "Go to \(page.title)",
                subtitle: page.section.rawValue, symbol: page.symbol) {
                    model.sidebar = page
                })
        }
        for order in SortOrder.allCases {
            items.append(CommandPaletteItem(
                id: "cmd-sort-\(order.rawValue)", title: "Sort by \(order.label)",
                subtitle: model.sortOrder == order ? "Current" : "Sorting",
                symbol: "arrow.up.arrow.down") {
                    model.sortOrder = order
                })
        }
        items.append(CommandPaletteItem(
            id: "cmd-filter-outdated", title: "Toggle Outdated Only",
            subtitle: model.filterOutdatedOnly ? "On" : "Off", symbol: "arrow.up.circle") {
                model.filterOutdatedOnly.toggle()
            })
        items.append(CommandPaletteItem(
            id: "cmd-filter-deps", title: "Toggle Hide Dependencies",
            subtitle: model.filterHideDependencies ? "On" : "Off", symbol: "shippingbox") {
                model.filterHideDependencies.toggle()
            })
        for grouping in ListGrouping.allCases {
            items.append(CommandPaletteItem(
                id: "cmd-group-\(grouping.rawValue)", title: "Group by \(grouping.title)",
                subtitle: model.listGrouping == grouping ? "Current" : "List grouping",
                symbol: "rectangle.stack") {
                    model.listGrouping = grouping
                })
        }
        return items
    }

    private var appItems: [CommandPaletteItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = trimmed.isEmpty
            ? model.quickSearchResults(query: "", among: apps, limit: 5)
            : model.quickSearchResults(query: trimmed, among: apps, limit: 12)
        return results.map { app in
            CommandPaletteItem(
                id: "app-\(app.uuid.uuidString)", title: app.name,
                subtitle: "\(app.appKind.label) · \(app.version)", symbol: app.symbol) {
                    model.sidebar = AppModel.sidebarPage(for: app.appKind)
                    model.selection = app.uuid
                }
        }
    }

    private var visibleItems: [CommandPaletteItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let commands = trimmed.isEmpty
            ? commandItems
            : commandItems.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed)
                    || $0.subtitle.localizedCaseInsensitiveContains(trimmed)
            }
        return commands + appItems
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search commands and packages", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { executeSelected() }
                    .accessibilityLabel("Search commands and packages")
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(Space.md)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                        paletteRow(item, at: index)
                    }
                    if visibleItems.isEmpty {
                        Text("No matches for “\(query)”")
                            .foregroundStyle(.secondary)
                            .padding(Space.md)
                    }
                }
                .padding(Space.xs)
            }
            .frame(maxHeight: 320)
            Divider()
            Text("↑↓ navigate · Return run · Esc dismiss")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(Space.sm)
        }
        .frame(width: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
        }
        .shadow(radius: Space.lg)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onKeyPress(.upArrow) { moveSelection(by: -1); return .handled }
        .onKeyPress(.downArrow) { moveSelection(by: 1); return .handled }
        .onKeyPress(.escape) { dismiss(); return .handled }
        .animation(quickAnimation, value: selectedIndex)
    }

    private func paletteRow(_ item: CommandPaletteItem, at index: Int) -> some View {
        let isSelected = index == selectedIndex
        return Button { execute(item) } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: item.symbol)
                    .frame(width: Space.xl, height: Space.xl)
                    .foregroundStyle(isSelected ? Palette.accentText : .secondary)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(item.title)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: Space.sm)
                if isSelected {
                    Image(systemName: "return")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
            }
            .padding(Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Palette.accent.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .onHover { hovering in
            if hovering { selectedIndex = index }
        }
        .accessibilityLabel("\(item.title), \(item.subtitle)")
    }

    private func moveSelection(by delta: Int) {
        guard !visibleItems.isEmpty else { return }
        selectedIndex = min(max(selectedIndex + delta, 0), visibleItems.count - 1)
    }

    private func executeSelected() {
        guard visibleItems.indices.contains(selectedIndex) else { return }
        execute(visibleItems[selectedIndex])
    }

    private func execute(_ item: CommandPaletteItem) {
        dismiss()
        item.action()
    }

    private func dismiss() {
        withAnimation(quickAnimation) { isPresented = false }
    }
}
