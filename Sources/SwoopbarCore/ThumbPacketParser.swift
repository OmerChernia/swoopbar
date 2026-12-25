import Foundation

/// What the thumb button and the trackpad tell the app.
public enum InputEvent: Equatable {
    case press
    case move(dx: Int, dy: Int)
    case release
    /// The previous hold ended without a release packet.
    case cancelled
    /// A click that needs no hold: a tap on the trackpad.
    case tap
}

/// Decodes HID++ 2.0 packets from Logitech's BLE channel.
/// Layout: [feature index][function << 4 | software id][data...], no report id or device index.
public struct ThumbPacketParser {
    public static let thumbControl = 0x00C3
    /// Used only when the "00c3 01" packet that normally arms movement never comes.
    public static let armFallback: TimeInterval = 0.06

    public private(set) var featureIndex: UInt8?
    public private(set) var isHeld = false
    private var armed = false
    private var pressedAt: TimeInterval = 0
    private var heldControls: [Int] = []

    public init() {}

    /// Forget everything, for example after a reconnect. Returns true if a hold was in progress.
    @discardableResult
    public mutating func reset() -> Bool {
        let was = isHeld
        self = ThumbPacketParser()
        return was
    }

    /// End the current hold but keep the learned feature index.
    public mutating func endHold() { isHeld = false; armed = false; heldControls = [] }

    public mutating func parse(_ b: [UInt8], at time: TimeInterval) -> [InputEvent] {
        guard b.count >= 6, b[1] & 0x0F == 0 else { return [] }   // software id 0 = event
        let function = b[1] >> 4
        if !isHeld, function == 0, let ids = Self.controls(b), ids.contains(Self.thumbControl) {
            featureIndex = b[0]
        }
        guard b[0] == featureIndex else { return [] }

        switch function {
        case 0:
            guard let ids = Self.controls(b) else { return [] }
            let down = ids.contains(Self.thumbControl)
            defer { heldControls = ids }
            if down && !isHeld { begin(time); return [.press] }
            // The same list twice means that the release between them was lost.
            if down && isHeld && ids == heldControls { begin(time); return [.cancelled, .press] }
            if !down && isHeld { endHold(); return [.release] }
            return []
        case 1:
            guard isHeld else { return [] }
            if !armed {
                guard time - pressedAt >= Self.armFallback else { return [] }   // stale jump after a press
                armed = true
            }
            return [.move(dx: Self.int16(b, 2), dy: Self.int16(b, 4))]
        case 2:
            guard isHeld, Self.uint16(b, 2) == Self.thumbControl else { return [] }
            if b[4] != 0 { armed = true; return [] }
            endHold()
            return [.release]
        default:
            return []
        }
    }

    private mutating func begin(_ time: TimeInterval) { isHeld = true; armed = false; pressedAt = time }

    /// Up to four control ids followed only by zeros; nil if the packet does not look like that.
    private static func controls(_ b: [UInt8]) -> [Int]? {
        var ids: [Int] = []
        var i = 2
        while i + 1 < b.count, i < 10 {
            let id = uint16(b, i)
            if id == 0 { break }
            ids.append(id); i += 2
        }
        return b[i...].allSatisfy { $0 == 0 } ? ids : nil
    }
    private static func uint16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
    private static func int16(_ b: [UInt8], _ i: Int) -> Int { Int(Int16(bitPattern: UInt16(uint16(b, i)))) }
}
