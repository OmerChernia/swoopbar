import AppKit
import SwiftUI
import SwoopbarCore

public struct TileModel: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let icon: NSImage
    public var tint: RGB
    /// The app's window, in the picture view.
    public var picture: NSImage?
    public init(id: String, name: String, icon: NSImage, tint: RGB, picture: NSImage? = nil) {
        self.id = id; self.name = name; self.icon = icon; self.tint = tint; self.picture = picture
    }
}

public extension Color {
    init(_ c: RGB) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) }
    static let stripBlue = Color(RGB(hex: 0x3B9BFF))
}

/// Offscreen pictures cannot show real glass, so samples use a flat stand-in.
private struct SampleRenderingKey: EnvironmentKey { static let defaultValue = false }
public extension EnvironmentValues {
    var isSampleRendering: Bool {
        get { self[SampleRenderingKey.self] }
        set { self[SampleRenderingKey.self] = newValue }
    }
}

struct Glass: ViewModifier {
    @Environment(\.isSampleRendering) private var sample
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if sample {
            content.background(shape.fill(.black.opacity(0.35))).overlay(shape.strokeBorder(.white.opacity(0.25)))
        } else {
            content.background(shape.fill(.black.opacity(0.36)))    // keeps white text legible on light screens
                .glassEffect(.regular, in: shape)
        }
    }
}
extension View {
    func glass(_ radius: CGFloat) -> some View { modifier(Glass(radius: radius)) }
}

struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .fullScreenUI; v.blendingMode = .behindWindow; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Mouse handling in plain AppKit. SwiftUI hover and gestures depend on the window being key and active,
/// which a panel of a background app may not be.
struct MouseArea: NSViewRepresentable {
    var onHover: (Bool) -> Void = { _ in }
    var onPress: (Bool) -> Void = { _ in }
    var onClick: () -> Void = {}
    var onRightClick: (() -> Void)?
    var onWheelClick: (() -> Void)?
    /// The drag so far, and whether it has ended.
    var onDrag: ((Drag, Bool) -> Void)?
    /// Otherwise only a sideways move starts a drag.
    var dragsAnyWay = false

    /// Points of the panel: x from its middle, y from its top.
    struct Drag { let start: CGPoint, point: CGPoint }

    final class Area: NSView {
        var area = MouseArea()
        private var inside = false, down: NSPoint?, dragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        /// `inVisibleRect` keeps one area right for every later size, so it is added once.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, trackingAreas.isEmpty else { return }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }
        /// Entering is told at every move: the model may have cleared its mark meanwhile, after a drop for example.
        private func hover(_ on: Bool) { if on || inside { inside = on; area.onHover(on) } }
        override func mouseEntered(with event: NSEvent) { hover(true) }
        override func mouseMoved(with event: NSEvent) { hover(true) }       // the pointer was already here when the panel opened
        override func mouseExited(with event: NSEvent) { hover(false) }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control), let right = area.onRightClick { right(); return }
            down = event.locationInWindow; dragging = false
            area.onPress(true)
        }
        override func mouseDragged(with event: NSEvent) {
            guard let down, let drag = area.onDrag else { return }
            let dx = event.locationInWindow.x - down.x, dy = event.locationInWindow.y - down.y
            if !dragging, (area.dragsAnyWay ? hypot(dx, dy) : abs(dx)) < 8 { return }
            dragging = true
            drag(Drag(start: place(down), point: place(event.locationInWindow)), false)
        }
        private func place(_ p: NSPoint) -> CGPoint {
            let size = window?.contentView?.bounds.size ?? .zero
            return CGPoint(x: p.x - size.width / 2, y: size.height - p.y)
        }
        override func mouseUp(with event: NSEvent) {
            guard let start = down else { return }
            down = nil
            area.onPress(false)
            if dragging { dragging = false; area.onDrag?(Drag(start: place(start), point: place(event.locationInWindow)), true) }
            else if bounds.contains(convert(event.locationInWindow, from: nil)) { area.onClick() }
        }
        // The wheel is handled only here, on what is inside our own panel.
        private var wheelDown = false
        override func otherMouseDown(with event: NSEvent) {
            if event.buttonNumber == 2, area.onWheelClick != nil { wheelDown = true } else { super.otherMouseDown(with: event) }
        }
        override func otherMouseUp(with event: NSEvent) {
            guard event.buttonNumber == 2, wheelDown else { super.otherMouseUp(with: event); return }
            wheelDown = false
            if bounds.contains(convert(event.locationInWindow, from: nil)) { area.onWheelClick?() }
        }
        override func rightMouseDown(with event: NSEvent) {
            if let right = area.onRightClick { right() } else { super.rightMouseDown(with: event) }
        }
    }
    func makeNSView(context: Context) -> Area { let v = Area(); v.area = self; return v }
    func updateNSView(_ v: Area, context: Context) { v.area = self }
}

public enum StripLayout {
    static let gap: CGFloat = 10
    static let padding: CGFloat = 16
    /// Tiles shrink so that any number of them fits the screen.
    public static func tileWidth(count: Int, screenWidth: CGFloat) -> CGFloat {
        let n = CGFloat(max(1, count))
        return max(24, min(156, (screenWidth - 80 - padding * 2 - gap * (n - 1)) / n))
    }
    public static func stripWidth(count: Int, tile: CGFloat) -> CGFloat {
        CGFloat(count) * tile + CGFloat(max(0, count - 1)) * gap + padding * 2
    }
}

struct TileView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tile: TileModel
    let width: CGFloat
    /// The app in use. A quiet mark that stays the same whatever the pointer or the hand does.
    var isCurrent = false
    /// The tile under the pointer, or the one a hold would jump to. Drawn over the other mark, never instead of it.
    let highlighted: Bool
    let tintOpacity: Double
    var pressed = false
    /// The current tile does not grow, so that its mark stays where it is.
    private var grows: Bool { highlighted && !isCurrent }
    /// Smaller over a picture, so that the window can be recognised around it.
    private var iconSize: CGFloat { tile.picture == nil ? 0.56 : 0.4 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.15, style: .continuous)
        VStack(spacing: width * 0.07) {
            Image(nsImage: tile.icon).resizable().interpolation(.high).scaledToFit()
                .frame(width: width * iconSize, height: width * iconSize)
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            if width > 60 {
                Text(tile.name).font(.system(size: max(10, width * 0.092), weight: .medium))
                    .foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 2)
                    .lineLimit(1).truncationMode(.tail).padding(.horizontal, 6)
            }
        }
        .frame(width: width, height: width)
        .background(shape.fill(LinearGradient(colors: [.clear, .black.opacity(0.38)], startPoint: .center, endPoint: .bottom)))   // behind the name
        .background(shape.fill(Color(tile.tint).opacity(tile.picture == nil ? tintOpacity : tintOpacity * 0.45)))
        .background { if let p = tile.picture { picture(p).clipShape(shape) } }
        .background(shape.fill(.white.opacity(0.05)))
        .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .overlay { if tile.picture != nil { shape.strokeBorder(Color(tile.tint).opacity(tintOpacity), lineWidth: max(1.5, width * 0.014)) } }
        .overlay { if isCurrent { currentMark(shape) } }
        .overlay {
            if highlighted {
                shape.strokeBorder(Color.stripBlue, lineWidth: max(2, width * 0.024))
                    .shadow(color: .stripBlue.opacity(0.9), radius: 9)
            }
        }
        .scaleEffect(pressed ? 0.98 : grows ? 1.07 : 1)
        .zIndex(highlighted ? 1 : 0)
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: highlighted)
        .animation(reduceMotion ? nil : .snappy(duration: 0.1), value: pressed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tile.name)
        .accessibilityValue(isCurrent ? "Current app" : "")
        .accessibilityAddTraits(highlighted ? [.isButton, .isSelected] : .isButton)
    }
    /// A thin white outline and a dot under the name, like the Dock's. The dark line inside keeps it visible on light pictures.
    private func currentMark(_ shape: RoundedRectangle) -> some View {
        let line = max(1.5, width * 0.012)
        return ZStack(alignment: .bottom) {
            shape.inset(by: line).strokeBorder(.black.opacity(0.35), lineWidth: 1)
            shape.strokeBorder(.white.opacity(0.8), lineWidth: line)
            Circle().fill(.white).frame(width: max(3, width * 0.034), height: max(3, width * 0.034))
                .shadow(color: .black.opacity(0.6), radius: 1.5)
                .padding(.bottom, width * 0.05)
        }
    }
    /// Dimmed, so that the icon and the name stand out on any window.
    private func picture(_ p: NSImage) -> some View {
        Image(nsImage: p).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            .frame(width: width, height: width, alignment: .center)
            .overlay(Color.black.opacity(0.38))
    }
}
