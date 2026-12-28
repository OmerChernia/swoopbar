import Foundation

/// Listing the windows of an app may move the desktop up behind the overview. Remembers where it was opened.
public struct OverviewTrip {
    public private(set) var home: Int?
    private var left = false
    public init() {}
    public mutating func open(at space: Int?) { home = space; left = false }
    /// Accessibility lists only windows of the Space that shows. The Space to go to first, or nil if this one will do.
    public static func detour(current: Int?, windowSpace: Int?) -> Int? {
        guard let windowSpace, windowSpace != current else { return nil }
        return windowSpace
    }
    public mutating func travelled() { left = true }
    /// The Space where it was opened is gone, or the window that was there is on another one now.
    public mutating func moved(to space: Int?) { home = space }
    /// The Space to go back to when the overview closes without a choice, also while still on the way.
    public mutating func close(cancelled: Bool) -> Int? {
        defer { home = nil; left = false }
        return cancelled && left ? home : nil
    }
}

/// Which show or hide of a panel is the newest. Delayed work keeps the turn it belongs to and does nothing once it is old:
/// a fade-out that ends late can not take away a panel that was shown again meanwhile.
public struct PanelLife {
    /// Seconds after a show at which the panel is looked for on the screen.
    public static let checks: [TimeInterval] = [0.06, 0.2, 0.6]
    public static let rebuildLimit = 2

    public private(set) var isOpen = false
    public private(set) var turn = 0
    private var rebuilds = 0
    public init() {}

    /// Always starts a new turn, also when the panel is open already.
    public mutating func show() -> Int { isOpen = true; rebuilds = 0; turn += 1; return turn }
    /// nil if there is nothing to hide.
    public mutating func hide() -> Int? {
        guard isOpen else { return nil }
        isOpen = false; turn += 1
        return turn
    }
    public func mayFinishHiding(_ t: Int) -> Bool { !isOpen && t == turn }
    public func mayCheck(_ t: Int) -> Bool { isOpen && t == turn }
    public var mayRebuildAgain: Bool { rebuilds < Self.rebuildLimit }
    /// A panel that is not on the screen is made anew, at most twice for one show.
    public mutating func mayRebuild(_ t: Int) -> Bool {
        guard mayCheck(t), rebuilds < Self.rebuildLimit else { return false }
        rebuilds += 1
        return true
    }
}
