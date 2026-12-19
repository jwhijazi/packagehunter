import AppKit
import PackageHunterKit
import SwiftUI

/// Every action that can be taken on one package, defined once and
/// reused by the detail header bar, the overflow menu, row context
/// menus, and the Package menu-bar menu (S-049). Performing an
/// action routes to the existing model operations unchanged.
enum PackageAction: String, CaseIterable, Identifiable {
    case update
    case check
    case reveal
    case copyPath
    case openHomepage
    case pin
    case favorite
    case askAI
    case remove

    var id: String { rawValue }

    /// Actions shown in the overflow (…) menu, in order.
    static var overflowActions: [PackageAction] {
        [.askAI, .copyPath, .openHomepage, .pin, .favorite]
    }

    func title(for app: DiscoveredApp) -> String {
        switch self {
        case .update:
            if app.isOutdated, !app.latestVersion.isEmpty, app.appKind != .brew {
                return "Update to \(app.latestVersion)"
            }
            return "Update"
        case .check:
            return "Check for Updates"
        case .reveal:
            return "Reveal in Finder"
        case .copyPath:
            return "Copy Path"
        case .openHomepage:
            return "Open Homepage"
        case .pin:
            return app.isPinned ? "Unpin" : "Pin"
        case .favorite:
            return app.isStarred ? "Remove from Favorites" : "Add to Favorites"
        case .askAI:
            return "Ask AI"
        case .remove:
            return "Remove…"
        }
    }

    func systemImage(for app: DiscoveredApp) -> String {
        switch self {
        case .update: "arrow.clockwise"
        case .check: "arrow.down.circle"
        case .reveal: "folder"
        case .copyPath: "doc.on.doc"
        case .openHomepage: "safari"
        case .pin: app.isPinned ? "pin.slash" : "pin"
        case .favorite: app.isStarred ? "star.fill" : "star"
        case .askAI: "sparkles"
        case .remove: "trash"
        }
    }

    func help(for app: DiscoveredApp) -> String {
        switch self {
        case .update:
            return app.appKind == .brew
                ? "Update \(app.formula) with Homebrew"
                : "Update \(app.name)"
        case .check:
            return "Ask the npm registry for the latest version of \(app.name)"
        case .reveal:
            return "Reveal in Finder (⌥⌘R)"
        case .copyPath:
            return "Copy Path (⇧⌘C)"
        case .openHomepage:
            return "Open \(app.homepageURL?.absoluteString ?? "homepage") in your browser"
        case .pin:
            return app.isPinned
                ? "Allow \(app.formula) to be upgraded again"
                : "Hold \(app.formula) at version \(app.version)"
        case .favorite:
            return app.isStarred ? "Remove from Favorites" : "Add to Favorites"
        case .askAI:
            return "Ask AI about \(app.name) (⌥⌘I)"
        case .remove:
            return "Remove \(app.name)… (⌘⌫)"
        }
    }

    func isAvailable(for app: DiscoveredApp, model: AppModel) -> Bool {
        switch self {
        case .update:
            return model.canUpdate(app)
        case .check:
            return app.appKind == .npm || app.appKind == .bun
                || (app.appKind == .rust && !app.formula.isEmpty)
                || (app.appKind == .python && !app.formula.isEmpty)
        case .reveal, .copyPath, .favorite, .askAI:
            return true
        case .openHomepage:
            return app.homepageURL != nil
        case .pin:
            return app.appKind == .brew
        case .remove:
            let operating = model.updatingUUID == app.uuid
                || model.removingUUID == app.uuid
                || model.pinningUUID == app.uuid
                || model.preparingRemoveUUID == app.uuid
            return model.canRemove(app)
                && (app.appKind == .npm || app.appKind == .bun || app.appKind == .brew || app.appKind == .swiftPackage
                    || (app.appKind == .rust && !app.formula.isEmpty)
                    || (app.appKind == .python && !app.formula.isEmpty))
                && !operating
        }
    }

    func perform(for app: DiscoveredApp, model: AppModel) {
        switch self {
        case .update:
            model.requestUpdateConfirmation(app)
        case .check:
            model.checkForUpdates(only: app)
        case .reveal:
            model.revealInFinder(app)
        case .copyPath:
            model.copyPath(app)
        case .openHomepage:
            model.openHomepage(app)
        case .pin:
            model.togglePin(app)
        case .favorite:
            model.toggleFavorite(app)
        case .askAI:
            model.presentAskAI(for: app)
        case .remove:
            model.requestRemoveConfirmation(app)
        }
    }

    private static func menuItem(_ action: PackageAction, for app: DiscoveredApp, model: AppModel) -> some View {
        Group {
            if action == .remove {
                Button(role: .destructive) {
                    action.perform(for: app, model: model)
                } label: {
                    Label(action.title(for: app), systemImage: action.systemImage(for: app))
                }
                .help(action.help(for: app))
            } else {
                Button {
                    action.perform(for: app, model: model)
                } label: {
                    Label(action.title(for: app), systemImage: action.systemImage(for: app))
                }
                .help(action.help(for: app))
            }
        }
    }

    /// The (…) overflow contents (S-049): Copy Path, Open Homepage
    /// when present, Pin/Unpin for Homebrew, Favorite toggle — plus
    /// Reveal when the compact bar variant folded it in.
    @ViewBuilder
    static func overflowItems(for app: DiscoveredApp, model: AppModel, includesReveal: Bool) -> some View {
        if includesReveal, PackageAction.reveal.isAvailable(for: app, model: model) {
            menuItem(.reveal, for: app, model: model)
        }
        ForEach(overflowActions.filter { $0.isAvailable(for: app, model: model) }) { action in
            menuItem(action, for: app, model: model)
        }
    }

    /// The actions a row's context menu offers, in order, filtered
    /// to what applies to this package (S-050): Update, Favorite,
    /// Reveal, Copy Path, Open Homepage, Remove. (Check and Pin
    /// live in the header bar/overflow and Package menu instead.)
    static func contextActions(for app: DiscoveredApp, model: AppModel) -> [PackageAction] {
        var result: [PackageAction] = []
        if PackageAction.update.isAvailable(for: app, model: model) { result.append(.update) }
        result.append(.askAI)
        result.append(.favorite)
        result.append(.reveal)
        result.append(.copyPath)
        if PackageAction.openHomepage.isAvailable(for: app, model: model) {
            result.append(.openHomepage)
        }
        if PackageAction.remove.isAvailable(for: app, model: model) { result.append(.remove) }
        return result
    }

    /// The row context-menu contents (S-050).
    @ViewBuilder
    static func contextItems(for app: DiscoveredApp, model: AppModel) -> some View {
        ForEach(contextActions(for: app, model: model)) { action in
            if action == .remove { Divider() }
            menuItem(action, for: app, model: model)
        }
    }
}
