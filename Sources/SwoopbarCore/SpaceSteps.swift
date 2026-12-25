import Foundation

/// How many Spaces to move, always from a freshly read order. Positive is right.
public enum SpaceSteps {
    /// nil if either Space is not in the list, so nothing is ever posted past an end.
    public static func between(_ current: Int, _ target: Int, in order: [Int]) -> Int? {
        guard let a = order.firstIndex(of: current), let b = order.firstIndex(of: target) else { return nil }
        return b - a
    }
    /// The Dock reads right as negative, and the other way round without natural scrolling.
    public static func eventSign(steps: Int, naturalScrolling: Bool) -> Int {
        let right = steps > 0
        return right == naturalScrolling ? -1 : 1
    }
}

/// Lets one burst of swipes finish before the next. While one runs, macOS reports Spaces on the way,
/// and counting from one of those could go past the last Space, which hangs the Dock for a while.
public struct BurstGate {
    /// A burst that never arrives is given up after this.
    public static func timeout(steps: Int) -> TimeInterval { 1 + perSwipe * Double(max(0, abs(steps) - 1)) }
    /// While macOS shows the desktop ("Show Desktop"), the Dock takes a quarter of a second for every swipe. Giving up
    /// earlier would start something new while it still moves.
    static let perSwipe: TimeInterval = 0.25
    /// Automatic rearranging may change the order just after an arrival.
    public static let settle: TimeInterval = 0.15

    public enum Check: Equatable { case waiting, arrived, failed }
    private var target: Int?
    private var startedAt: TimeInterval = 0
    private var limit: TimeInterval = 1
    private var freeAt: TimeInterval = 0
    public init() {}

    public func mayStart(at time: TimeInterval) -> Bool { target == nil && time >= freeAt }
    public mutating func start(target: Int, steps: Int = 1, at time: TimeInterval) { self.target = target; startedAt = time; limit = Self.timeout(steps: steps) }
    public mutating func check(current: Int?, at time: TimeInterval) -> Check {
        guard let target else { return .failed }
        if current == target { self.target = nil; freeAt = time + Self.settle; return .arrived }
        guard time - startedAt >= limit else { return .waiting }
        self.target = nil; freeAt = time + Self.settle
        return .failed
    }
}

/// Which Spaces were seen last, to choose between several of one app.
public struct SpaceRecency {
    private var ids: [Int] = []
    public init() {}
    public mutating func note(_ id: Int) {
        ids.removeAll { $0 == id }
        ids.append(id)
        if ids.count > 50 { ids.removeFirst() }
    }
    /// The last seen of the candidates, else the first candidate.
    public func latest(of candidates: [Int]) -> Int? { ids.last { candidates.contains($0) } ?? candidates.first }
}

public enum MissionControl {
    /// From the layers of the Dock's windows on the screen: Mission Control and Exposé add layers 18 and 20.
    public static func isOpen(dockLayers: [Int]) -> Bool { dockLayers.contains(18) && dockLayers.contains(20) }
}
