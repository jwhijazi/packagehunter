import Foundation

/// Ranking for the menu-bar quick search (S-037): name prefix first,
/// then name contains, then path contains; favorites lead within a
/// tier. An empty query is all one tier, so favorites come first.
public enum QuickSearch {
    public static func ranked(query: String, among apps: [ScannedApp], limit: Int = 8) -> [ScannedApp] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func tier(of app: ScannedApp) -> Int {
            if needle.isEmpty { return 0 }
            let name = app.name.lowercased()
            if name.hasPrefix(needle) { return 0 }
            if name.contains(needle) { return 1 }
            if app.path.lowercased().contains(needle) { return 2 }
            return 3
        }
        return apps
            .filter { tier(of: $0) < 3 }
            .sorted {
                let left = (tier(of: $0), $0.isStarred ? 0 : 1, $0.name.lowercased())
                let right = (tier(of: $1), $1.isStarred ? 0 : 1, $1.name.lowercased())
                return left.0 != right.0 ? left.0 < right.0
                    : left.1 != right.1 ? left.1 < right.1
                    : left.2.localizedStandardCompare(right.2) == .orderedAscending
            }
            .prefix(limit)
            .map { $0 }
    }
}
