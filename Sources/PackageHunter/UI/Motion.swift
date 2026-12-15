import SwiftUI

/// Animation tokens. Every animation in the app goes through here so
/// Reduce Motion can be applied everywhere from one place: callers
/// pass `reduceMotion ? nil : Motion.quick` to `withAnimation`.
enum Motion {
    /// Quick feedback: label swaps, small state changes.
    static let quick: Animation = .snappy(duration: 0.2)
}
