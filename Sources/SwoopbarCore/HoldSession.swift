import Foundation

/// One press of the thumb button from press to release, without any UI.
public struct HoldSession {
    public static let clickLimit: TimeInterval = 1.0 / 3.0
    /// Shorter presses with movement are flicks: always exactly one app, however fast the hand moved.
    public static let flickLimit: TimeInterval = 0.25
    public static let flickNudge = 12.0
    /// The strip waits this long, so that a short click or a flick does not flash it.
    public static let showDelay: TimeInterval = 0.2
    /// Ends a hold whose release was lost.
    public static let maximumHold: TimeInterval = 30

    public enum Outcome: Equatable { case click, stay, jump(Int) }

    public let startedAt: TimeInterval
    public private(set) var selection: StripSelection

    public init(count: Int, start: Int, units: Double, at time: TimeInterval) {
        startedAt = time
        selection = StripSelection(count: count, start: start, units: units)
    }

    public mutating func move(dx: Int) { selection.move(dx: dx) }

    /// The tile to show or jump to.
    public func index(at time: TimeInterval) -> Int {
        guard time - startedAt < Self.flickLimit else { return selection.index }
        guard abs(selection.sum) >= min(Self.flickNudge, selection.units) else { return selection.start }
        return min(selection.count - 1, max(0, selection.start + (selection.sum < 0 ? -1 : 1)))
    }
    public func shouldShow(at time: TimeInterval) -> Bool { time - startedAt >= Self.showDelay }
    public func isExpired(at time: TimeInterval) -> Bool { time - startedAt >= Self.maximumHold }

    public func release(at time: TimeInterval) -> Outcome {
        let i = index(at: time)
        if i != selection.start { return .jump(i) }
        return !selection.hasMoved && time - startedAt < Self.clickLimit ? .click : .stay
    }
}

/// Joins the parts of a hold when the button bounces: an MX Master 3S reported
/// a new press 50 to 92 ms after a release, in the middle of a drag.
public struct HoldMachine {
    public static let bounce: TimeInterval = 0.1
    /// Bounces followed drags, or contacts under 40 ms; never a flick or a click. So those are not delayed.
    public static let shortestPress: TimeInterval = 0.05
    public private(set) var session: HoldSession?
    private var releasedAt: TimeInterval?
    private var bounced = false
    public init() {}

    /// True if this press continues the current hold.
    public mutating func resume(at time: TimeInterval) -> Bool {
        guard session != nil, let r = releasedAt, time - r < Self.bounce else { return false }
        releasedAt = nil
        bounced = true
        return true
    }
    public mutating func begin(_ s: HoldSession) { session = s; releasedAt = nil; bounced = false }
    public mutating func move(dx: Int) { if releasedAt == nil { session?.move(dx: dx) } }
    public mutating func release(at time: TimeInterval) { if session != nil, releasedAt == nil { releasedAt = time } }
    public mutating func cancel() { session = nil; releasedAt = nil; bounced = false }

    /// The finished hold, once the release has proved real. A new press also proves it.
    public mutating func finish(at time: TimeInterval, force: Bool = false) -> (HoldSession, HoldSession.Outcome, TimeInterval)? {
        guard let s = session, let r = releasedAt else { return nil }
        let held = r - s.startedAt
        let certain = !bounced && held >= Self.shortestPress && held < HoldSession.flickLimit
        guard force || certain || time - r >= Self.bounce else { return nil }
        cancel()
        return (s, s.release(at: r), r)
    }
}
