import Foundation

/// One finger on the trackpad, in millimetres.
public struct Touch: Equatable {
    public let id: Int
    public let x, y: Double
    /// Length of the contact; a palm is much longer than a fingertip.
    public let size: Double
    public init(id: Int, x: Double, y: Double, size: Double = 9) { self.id = id; self.x = x; self.y = y; self.size = size }
}

/// Three fingers sideways hold the strip, a three-finger tap opens the overview. Everything else is left to macOS.
/// Gives the same events as the thumb button, so that selection, flicks and jumps are shared.
public struct TrackpadGesture {
    /// Fingers of one gesture land within this time. A third finger added to a scroll is not ours.
    public static let landing: TimeInterval = 0.2
    public static let tapLimit: TimeInterval = 0.25
    public static let tapDrift = 2.0
    /// Movement that decides whether the gesture is sideways, in mm.
    public static let decision = 3.0
    public static let palm = 22.0
    /// Fingers never lift at the same instant, and a contact may drop out for a frame.
    public static let lift: TimeInterval = 0.04
    /// So that one app at sensitivity 4 (70 units) is 9 mm of finger movement.
    public static let unitsPerMillimetre = 70.0 / 9

    private enum State { case idle, landing(since: TimeInterval), resting(since: TimeInterval), holding, tapping(since: TimeInterval), notOurs }
    private var state = State.idle
    private var last: [Int: Touch] = [:]
    private var moved = (x: 0.0, y: 0.0)
    private var fraction = 0.0
    private var missingSince: TimeInterval?
    public init() {}

    public var isHolding: Bool { if case .holding = state { true } else { false } }

    public mutating func frame(_ all: [Touch], at time: TimeInterval) -> [InputEvent] {
        let touches = all.filter { $0.size < Self.palm }
        defer { last = Dictionary(touches.map { ($0.id, $0) }) { a, _ in a } }
        // The average movement of the fingers that were there before, so that a finger that comes or goes makes no jump.
        var step = (x: 0.0, y: 0.0), known = 0.0
        for t in touches { if let old = last[t.id] { step.x += t.x - old.x; step.y += t.y - old.y; known += 1 } }
        if known > 0 { step.x /= known; step.y /= known }

        switch state {
        case .idle:
            if touches.isEmpty { return [] }
            state = .landing(since: time)
            return land(touches.count, since: time, at: time)
        case .landing(let since):
            if touches.isEmpty { state = .idle; return [] }
            return land(touches.count, since: since, at: time)
        case .resting(let since):
            if touches.count > 3 { state = .notOurs; return [] }
            if touches.count < 3 {
                let still = hypot(moved.x, moved.y) < Self.tapDrift
                state = still && time - since <= Self.tapLimit ? .tapping(since: time) : .notOurs
                return touches.isEmpty ? up(at: time) : []
            }
            moved.x += step.x; moved.y += step.y
            guard hypot(moved.x, moved.y) >= Self.decision else { return [] }
            guard abs(moved.x) > abs(moved.y) else { state = .notOurs; return [] }        // Mission Control and friends
            state = .holding
            missingSince = nil; fraction = 0
            return [.press] + move(moved.x)
        case .holding:
            if touches.count > 3 { state = .notOurs; return [.cancelled] }
            if touches.count == 3 { missingSince = nil; return move(step.x) }
            if touches.isEmpty { state = .idle; return [.release] }
            guard let missingSince else { self.missingSince = time; return [] }
            guard time - missingSince >= Self.lift else { return [] }
            state = .notOurs        // the other fingers may stay down for a while
            return [.release]
        case .tapping(let since):
            if touches.isEmpty { return up(at: time) }
            if touches.count > 2 || time - since > Self.landing { state = .notOurs }
            return []
        case .notOurs:
            if touches.isEmpty { state = .idle }
            return []
        }
    }
    /// The trackpad went away, the Mac sleeps, or no frames come any more. True if a hold was cut.
    public mutating func reset() -> Bool {
        defer { state = .idle; last = [:]; missingSince = nil }
        return isHolding
    }
    /// The app gave up on this hold by itself.
    public mutating func endHold() { if isHolding { state = .notOurs } }

    private mutating func land(_ count: Int, since: TimeInterval, at time: TimeInterval) -> [InputEvent] {
        if count > 3 { state = .notOurs; return [] }
        if count < 3 { if time - since > Self.landing { state = .notOurs }; return [] }
        moved = (0, 0)
        state = time - since <= Self.landing ? .resting(since: since) : .notOurs
        return []
    }
    private mutating func up(at time: TimeInterval) -> [InputEvent] {
        defer { state = .idle }
        if case .tapping(let since) = state, time - since <= Self.landing { return [.tap] }
        return []
    }
    private mutating func move(_ millimetres: Double) -> [InputEvent] {
        fraction += millimetres * Self.unitsPerMillimetre
        let whole = fraction.rounded(.towardZero)
        fraction -= whole
        return whole == 0 ? [] : [.move(dx: Int(whole), dy: 0)]
    }
}
