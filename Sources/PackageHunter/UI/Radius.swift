import SwiftUI

/// Corner radii, on the same 4 pt grid as `Space` (Grid.swift).
/// Inner corners are concentric: inner radius = outer radius − inset.
enum Radius {
    /// Controls and chips (accent picker swatches).
    static let sm: CGFloat = 8
    /// Cards and previews.
    static let md: CGFloat = 12
}
