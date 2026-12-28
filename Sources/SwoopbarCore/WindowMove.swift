import CoreGraphics
import Foundation

/// Where things are when there is more than one display. Screen coordinates here have y going up, as in AppKit;
/// the overview of a display counts x from its middle and y down from its top.
public enum DisplayMap {
    public static func global(_ p: CGPoint, in display: CGRect) -> CGPoint { CGPoint(x: display.midX + p.x, y: display.maxY - p.y) }
    public static func local(_ p: CGPoint, in display: CGRect) -> CGPoint { CGPoint(x: p.x - display.midX, y: display.maxY - p.y) }
    /// The display under a point. The pointer can be on the top line but not on the bottom one.
    public static func index(of p: CGPoint, in displays: [CGRect]) -> Int? {
        displays.firstIndex { p.x >= $0.minX && p.x < $0.maxX && p.y > $0.minY && p.y <= $0.maxY }
    }
    /// Accessibility counts y down from the top of the first display, whose height this needs. Works both ways.
    public static func flipped(_ r: CGRect, height: CGFloat) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }
    /// The same place on another display: as far from the edges, in proportion. Smaller only if it would not fit.
    public static func fit(_ window: CGRect, from: CGRect, to: CGRect) -> CGRect {
        func along(_ start: CGFloat, _ length: CGFloat, _ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat)) -> (CGFloat, CGFloat) {
            let new = min(length, to.1), room = from.1 - length
            let share = room > 1 ? min(1, max(0, (start - from.0) / room)) : 0.5
            return ((to.0 + (to.1 - new) * share).rounded(), new.rounded(.down))
        }
        let x = along(window.minX, window.width, (from.minX, from.width), (to.minX, to.width))
        let y = along(window.minY, window.height, (from.minY, from.height), (to.minY, to.height))
        return CGRect(x: x.0, y: y.0, width: x.1, height: y.1)
    }
}

public enum MoveSide: Equatable, Sendable { case source, target }

/// What moving one window to another display needs from macOS. Tests use a made-up one.
@MainActor public protocol MoveWorld: AnyObject {
    /// The user did something else meanwhile.
    var isStopped: Bool { get }
    var isFullScreen: Bool { get }
    func canBeFullScreen() async -> Bool
    func isMinimized() async -> Bool
    func setMinimized(_ on: Bool) async -> Bool
    func leave() async -> Bool
    /// Full screen on that display. The window is on its desktop already.
    func enter(on side: MoveSide) async -> Bool
    /// As an ordinary window on the desktop of that display, where it can be seen. True only if it really is there.
    func put(on side: MoveSide) async -> Bool
}

/// One window from one display to another. If a step fails, it goes back to how it was.
@MainActor public enum WindowMove {
    public enum Outcome: Equatable, Sendable {
        case done
        case cannot                  // it has no full screen; nothing was moved
        case undone                  // it did not work, and the window is as before
        case stuck                   // it did not work, and the window is not as before
    }
    public static func run(fullScreen: Bool, in world: some MoveWorld) async -> Outcome {
        let was = world.isFullScreen
        if fullScreen, !was, await !world.canBeFullScreen() { return .cannot }
        if world.isStopped { return .undone }
        let small = was ? false : await world.isMinimized()
        if was, await !world.leave(), world.isFullScreen { return .undone }
        if small, await !world.setMinimized(false) { return .undone }
        if !world.isStopped, await world.put(on: .target) {
            if !fullScreen { return .done }
            // Also if the user stopped by now: half way is never left alone.
            if await twice({ await world.enter(on: .target) }) { return .done }
        }
        guard await twice({ await world.put(on: .source) }) else { return .stuck }
        if was { return await twice({ await world.enter(on: .source) }) ? .undone : .stuck }
        if small { _ = await world.setMinimized(true) }
        return .undone
    }
    private static func twice(_ step: () async -> Bool) async -> Bool {
        if await step() { return true }
        return await step()
    }
}
