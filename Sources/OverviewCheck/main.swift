// Sends real mouse and key events to the real overview panel, placed outside the screen.
// The panel may hold the keyboard for the few seconds this runs. Does not move the pointer.
import AppKit
import SwiftUI
import SwoopbarCore
import SwoopbarUI

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let overview = OverviewPanel(), m = overview.model
let icon = NSWorkspace.shared.icon(for: .applicationBundle)
m.tiles = ["a", "b", "c", "d"].map { TileModel(id: $0, name: $0, icon: icon, tint: RGB(0.5, 0.5, 0.5)) }
m.groups = [GroupModel(id: "g1", name: "g1", icon: icon, count: 1), GroupModel(id: "g2", name: "g2", icon: icon, count: 2)]
var got: [String] = []
m.onTile = { got.append("tile " + $0) }
m.onGroup = { got.append("group " + $0) }
m.onReorder = { got.append("order " + $0.joined()) }
m.onClose = { got.append("close " + $0) }
let size = NSSize(width: 1600, height: 900)
let place = NSRect(origin: NSPoint(x: -20000, y: -20000), size: size)
var said: [String] = []
overview.host.log = { said.append($0) }
overview.host.problem = { w, _ in w.isVisible ? nil : "test" }        // outside the screen the real check has nothing to find
overview.place(place, reason: "test", takesKeyboard: false)
let window = overview.window

func spin(_ s: Double = 0.15) {
    let end = Date().addingTimeInterval(s)
    while Date() < end { if let e = app.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { app.sendEvent(e) } }
}
func send(_ type: NSEvent.EventType, _ p: NSPoint) {
    app.postEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
    spin(0.06)
}
/// NSEvent cannot make a wheel click, so the view gets a stand-in directly.
final class WheelEvent: NSEvent {
    var at = NSPoint.zero
    override var buttonNumber: Int { 2 }
    override var locationInWindow: NSPoint { at }
}
func wheel(_ p: NSPoint) {
    let e = WheelEvent(); e.at = p
    guard let v = view(p) else { return }
    v.otherMouseDown(with: e); v.otherMouseUp(with: e); spin(0.05)
}
func click(_ p: NSPoint) { send(.leftMouseDown, p); send(.leftMouseUp, p) }
var failed = 0
func expect(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name, ok ? "" : "\(got)"); if !ok { failed += 1 }; got = [] }

spin(0.6)
print("placed at", window.frame, "key:", window.isKeyWindow)
// The strip is centred, 60 points from the top.
let left = (size.width - StripLayout.stripWidth(count: 4, tile: 156)) / 2 + 16
func tile(_ i: Int) -> NSPoint { NSPoint(x: left + CGFloat(i) * 166 + 78, y: size.height - 60 - 16 - 78) }
func view(_ p: NSPoint) -> NSView? { window.contentView?.hitTest(p) }
func move(_ p: NSPoint) {
    let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    view(p)?.mouseMoved(with: e); spin(0.05)
}
print("hit", view(tile(2)).map { "\(type(of: $0)) areas \($0.trackingAreas.count)" } ?? "nothing")
move(tile(2)); expect("hover marks the tile", m.hovered == .tile("c"))
expect("hover area works when the app is not active", view(tile(2))?.trackingAreas.contains { $0.options.contains(.activeAlways) } == true)
send(.leftMouseDown, tile(1)); expect("press shows at once", m.pressed == .tile("b"))
send(.leftMouseUp, tile(1)); expect("click goes to the tile", got == ["tile b"] && m.pressed == nil)
send(.rightMouseDown, tile(3)); send(.rightMouseUp, tile(3)); expect("right click opens colours", m.paletteTile == "d" && got.isEmpty)
click(tile(0)); expect("click closes colours without a jump", m.paletteTile == nil && got.isEmpty)
send(.leftMouseDown, tile(0)); send(.leftMouseDragged, tile(1)); send(.leftMouseDragged, tile(2)); send(.leftMouseUp, tile(2))
expect("drag changes the order", got == ["order bcad"])
m.onAction = { got.append("\($0) \($1)") }
m.onLower = { got.append("lower " + $0) }
let below = NSPoint(x: tile(1).x, y: size.height - 400)
send(.leftMouseDown, tile(1)); send(.leftMouseDragged, below); expect("dragging down freezes the row", m.isFrozen && got.isEmpty)
send(.leftMouseUp, below); expect("drop below leaves full screen, order untouched", got == ["lower b"] && !m.isFrozen)
send(.leftMouseDown, tile(1)); send(.leftMouseDragged, below); send(.leftMouseDragged, tile(1)); send(.leftMouseUp, tile(1)); spin(0.3)
expect("down and back up does nothing", got.isEmpty)
m.onLower = { id in m.lower(m.tiles.first { $0.id == id }!) }
let before = (m.tiles, m.groups)
m.hovered = nil; m.current = 2
send(.leftMouseDown, tile(1)); send(.leftMouseDragged, below); send(.leftMouseUp, below)
expect("a dropped tile is below at once", m.tiles.map(\.id) == ["a", "c", "d"] && m.groups.first?.id == "b" && m.working == .group("b") && m.isFrozen && m.current == 1)
spin(0.3)
let viewL = window.contentView!, repL = viewL.bitmapImageRepForCachingDisplay(in: viewL.bounds)!
viewL.cacheDisplay(in: viewL.bounds, to: repL)
try? repL.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "build/samples/overview-lowered.png"))
m.finishWorking(); (m.tiles, m.groups) = before; m.current = 0; spin(0.3)
m.onLower = { got.append("lower " + $0) }
let corner = NSPoint(x: tile(2).x - 78 + 18, y: tile(2).y + 78 - 18)
move(tile(2)); spin(0.2); click(corner); expect("red button closes, not a jump", got == ["close tile(\"c\")"])
move(tile(2)); click(NSPoint(x: corner.x + 26, y: corner.y)); expect("yellow button minimises", got == ["minimize tile(\"c\")"])
let view1 = window.contentView!, rep1 = view1.bitmapImageRepForCachingDisplay(in: view1.bounds)!
move(tile(2)); spin(0.3); view1.cacheDisplay(in: view1.bounds, to: rep1)
try? rep1.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "build/samples/overview-buttons.png"))
wheel(tile(3)); expect("wheel click closes", got == ["close tile(\"d\")"])
m.working = .tile("d"); wheel(tile(3)); expect("one action at a time", got.isEmpty); m.working = nil
// Two apps on one tile: each half closes its own window, the whole tile is one jump and comes down as two apps.
let four = m.tiles, below4 = m.groups, pairID = TileID.of(["c", "x"])!
m.tiles[2] = TileModel(pair: pairID, ["x", "c"].map { .init(id: $0, name: $0, icon: icon, tint: RGB(0.5, 0.5, 0.5)) }); spin(0.3)
func inPair(_ x: CGFloat, _ y: CGFloat = 0) -> NSPoint { NSPoint(x: tile(2).x + x, y: tile(2).y + y) }
got = []; click(inPair(-30)); click(inPair(30)); expect("a pair is one tile to jump to", got == ["tile \(pairID)", "tile \(pairID)"])
wheel(inPair(-30)); wheel(inPair(30)); expect("wheel click closes the half under it", got == ["close part(tile: \"\(pairID)\", app: \"x\")", "close part(tile: \"\(pairID)\", app: \"c\")"])
move(inPair(-20)); spin(0.2); click(inPair(18, 60)); let alone0 = got; got = []; move(inPair(-20)); spin(0.2); click(inPair(-60, 60)); move(inPair(20)); spin(0.2); click(inPair(18, 60)); let redOnes = got
expect("only the half under the pointer has buttons", alone0 == ["tile \(pairID)"]); got = redOnes
expect("red button on each half", got == ["close part(tile: \"\(pairID)\", app: \"x\")", "close part(tile: \"\(pairID)\", app: \"c\")"])
move(inPair(20)); spin(0.2); click(inPair(44, 60)); expect("yellow button of the right half", got == ["minimize part(tile: \"\(pairID)\", app: \"c\")"])
m.onSplit = { got.append("split " + $0) }
m.offersJoining = true
move(inPair(20)); spin(0.3); shot("overview-pair-buttons"); click(inPair(-30, -60)); expect("the button at the bottom splits a pair", got == ["split \(pairID)"])
m.lower(m.tiles[2]); expect("a pair comes down as two apps", m.tiles.map(\.id) == ["a", "b", "d"] && m.groups.prefix(2).map(\.id) == ["x", "c"] && m.isFrozen)
m.finishWorking(); m.tiles = four; m.groups = below4; spin(0.3)
m.tiles[0] = TileModel(id: AppID.desktop, name: "Desktop", icon: icon, tint: RGB(0.5, 0.5, 0.5)); spin(0.2)
move(tile(0)); spin(0.2); wheel(tile(0)); send(.leftMouseDown, tile(0)); send(.leftMouseDragged, below); send(.leftMouseUp, below)
expect("the desktop cannot be closed or lowered", got.isEmpty)
m.tiles[0] = TileModel(id: "a", name: "a", icon: icon, tint: RGB(0.5, 0.5, 0.5)); spin(0.3)
// The middle of another tile joins, its edges and the gaps change the order.
m.joinable = { id in got.append("asks " + id); return Set(["a", "b", "c", "d"]).subtracting([id]) }
m.onJoin = { got.append("join \($0) \($1.map(String.init) ?? "-") \($2) \($3)") }
func over(_ i: Int, _ x: CGFloat) -> NSPoint { NSPoint(x: tile(i).x + x, y: tile(i).y) }
/// As the window server draws this one window of our own. `cacheDisplay` would ignore which tile is in front.
func shot(_ name: String) {
    typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let s = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
          let image = unsafeBitCast(s, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue() else { print("no picture for", name); return }
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "build/samples/\(name).png"))
}
/// Of a dragged tile, a little above its icon.
func brightness(_ p: NSPoint) -> CGFloat { pixel(NSPoint(x: p.x, y: p.y + 62)).usingColorSpace(.deviceRGB)?.brightnessComponent ?? -1 }
/// The colour in the middle of a place of the row: is a tile there, and is it lit?
func pixel(_ p: NSPoint) -> NSColor {
    let v = window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    let k = CGFloat(rep.pixelsWide) / v.bounds.width
    return rep.colorAt(x: Int(p.x * k), y: Int((v.bounds.height - p.y) * k))!
}
let still = NSPoint(x: tile(2).x + 60, y: tile(2).y + 60), atRest = pixel(still)
send(.leftMouseDown, tile(0)); send(.leftMouseDragged, over(1, 60)); send(.leftMouseDragged, over(2, -58)); spin(0.3)
expect("asked once for the drag, and nothing is lit at the edge", got == ["asks a"] && m.join == nil)
expect("the tile ahead has not moved away", pixel(still) == atRest)
send(.leftMouseDragged, over(2, -40)); spin(0.12); expect("its middle lights up quickly, on the half under the pointer", m.join?.tile == "c" && m.join?.side == .left)
send(.leftMouseDragged, over(2, 40)); spin(0.3); expect("and follows the pointer to the other half", m.join?.tile == "c" && m.join?.side == .right)
shot("overview-join-real")
send(.leftMouseUp, over(2, 40)); spin(0.3)
expect("dropping there joins and keeps the order", got == ["join a - c right"] && m.join == nil && !m.isFrozen && m.tiles.map(\.id) == ["a", "b", "c", "d"])
send(.leftMouseDown, tile(0)); send(.leftMouseDragged, over(1, 40)); spin(0.2); send(.leftMouseDragged, over(1, 70)); expect("the far edge puts it out", m.join == nil)
spin(0.3); shot("overview-drag-between"); got = []
// Where a covers c, a's own dark backing shows, not c's light card through it.
let alone = brightness(over(1, 0)), both = brightness(over(1, 130))
expect("the dragged tile is in front, and nothing shows through", abs(alone - both) < 0.03)
send(.leftMouseUp, over(1, 70)); spin(0.2); expect("a drop there reorders", got == ["order bacd"])
send(.leftMouseDown, tile(0)); send(.leftMouseDragged, over(2, 10)); send(.leftMouseUp, over(2, 10)); expect("a quick drop on a tile reorders as before", got == ["asks a", "order bcad"])
send(.leftMouseDown, tile(3)); send(.leftMouseDragged, over(2, -10)); send(.leftMouseUp, over(2, -10)); expect("and to the left", got == ["asks d", "order abdc"])
send(.leftMouseDown, tile(0)); send(.leftMouseDragged, tile(1)); spin(0.2); send(.leftMouseDragged, below); expect("going down puts it out", m.join == nil); spin(0.3); shot("overview-drag-down")
send(.leftMouseUp, below); expect("and still leaves full screen", got == ["lower a"]); spin(0.3)
m.joinable = { _ in [] }
send(.leftMouseDown, tile(0)); send(.leftMouseDragged, tile(2)); spin(0.3); expect("where nothing can be joined, nothing lights up", m.join == nil)
send(.leftMouseUp, tile(2)); spin(0.3); expect("and it reorders", got == ["order bcad"])
let quietBack = NSPoint(x: 100, y: 500), backAtRest = pixel(quietBack)
let wasTiles = m.tiles
let striped = NSImage(size: NSSize(width: 512, height: 288), flipped: true) { r in
    NSColor.white.setFill(); r.fill()
    for n in 0..<8 { [NSColor.systemOrange, .systemBlue, .black][n % 3].setFill(); NSRect(x: 30, y: 20 + n * 32, width: 400 - n * 30, height: 14).fill() }
    return true
}
for i in m.tiles.indices { m.tiles[i].picture = striped }
m.startJoining("a", to: "c", .right, "Joining both apps on one screen…  Click to stop."); overview.letThrough(true); spin(0.06); shot("overview-joining-start"); spin(0.6)
expect("one shared tile at once, in the place of the target", m.tiles.map(\.id) == ["b", TileID.of(["a", "c"])!, "d"] && m.tiles[1].parts.map(\.id) == ["c", "a"])
expect("opaque while macOS works", m.isFrozen && m.isBusy && m.isCovered && pixel(quietBack) != backAtRest && window.ignoresMouseEvents)
shot("overview-joining-real"); spin(1.5); shot("overview-joining-later")
send(.leftMouseDown, tile(1)); send(.leftMouseDragged, tile(3)); send(.leftMouseUp, tile(3)); spin(0.2); expect("no second one at a time", got.isEmpty)
overview.letThrough(false)
m.finishWorking(); m.isTravelling = false; m.uncover(); m.tiles = wasTiles; m.carryBack(); m.hovered = nil; spin(0.4)
expect("and see-through again after it", pixel(quietBack) == backAtRest && !window.ignoresMouseEvents)
var group: NSPoint?
for y in stride(from: size.height - 270, to: size.height - 460, by: -10) where group == nil {
    let p = NSPoint(x: size.width / 2 - 90, y: y)
    move(p); if m.hovered == .group("g1") { group = NSPoint(x: p.x, y: y - 20) }
}
expect("hover marks a window group", group != nil)
if let group { click(group); expect("click goes to the group", got == ["group g1"])
    m.onFullScreen = { got.append("full \($0) \($1.map(String.init) ?? "-") \($2)") }
    send(.leftMouseDown, group); send(.leftMouseDragged, NSPoint(x: group.x, y: group.y + 5)); send(.leftMouseUp, NSPoint(x: group.x, y: group.y + 5))
    expect("a tiny move is still a click", got == ["group g1"] && m.carry == nil)
    send(.leftMouseDown, group); send(.leftMouseDragged, NSPoint(x: group.x, y: group.y + 30))
    m.joinable = { _ in ["a", "b", "c", "d"] }
    expect("carried, no gap below", m.carry?.id == "g1" && m.gap == nil && m.isFrozen)
    // With the gap open the row has five places, the third one in the middle.
    send(.leftMouseDragged, NSPoint(x: size.width / 2, y: tile(0).y)); expect("gap in the middle", m.gap == 2)
    send(.leftMouseDragged, NSPoint(x: size.width / 2 + 340, y: tile(0).y)); expect("gap at the end", m.gap == 4)
    send(.leftMouseDragged, NSPoint(x: size.width / 2 - 340, y: tile(0).y)); expect("gap at the start", m.gap == 0)
    spin(0.3)
    let host = window.contentView!, rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "build/samples/overview-carry.png"))
    send(.leftMouseUp, NSPoint(x: size.width / 2 - 340, y: tile(0).y)); expect("drop asks for full screen", got == ["full g1 - 0"] && m.isBusy)
    m.carryBack(.init("no")); spin(0.5)
    expect("failure brings it back with a line, order untouched", got.isEmpty && m.carry == nil && m.notice?.text == "no" && m.tiles.map(\.id) == ["a", "b", "c", "d"])
    // Slowly up to the middle of a tile, and to and fro on it: it stays, and lights up.
    got = []
    send(.leftMouseDown, group); send(.leftMouseDragged, NSPoint(x: tile(1).x, y: group.y + 60))
    for x in [-20.0, 0, 20, 40, 10, -30] { send(.leftMouseDragged, over(1, x)); spin(0.05) }
    expect("a tile under one from below stays and lights up", m.gap == nil && m.join?.tile == "b" && m.join?.side == .left)
    spin(0.3); shot("overview-join-below")
    send(.leftMouseDragged, over(1, 83)); spin(0.3); expect("at its edge a gap opens", m.gap == 2 && m.join == nil)
    send(.leftMouseDragged, NSPoint(x: over(1, 0).x - 83, y: tile(1).y)); spin(0.3); expect("the tile beside the gap lights up in its new place, the gap stays", m.gap == 2 && m.join?.tile == "b" && m.join?.side == .right || m.join?.side == .left)
    got = []; send(.leftMouseUp, NSPoint(x: over(1, 0).x - 83, y: tile(1).y)); expect("a drop there joins", got.count == 1 && got[0].hasPrefix("join g1 - b"))
    m.carryBack(); spin(0.4); got = []
    send(.leftMouseDown, group); send(.leftMouseDragged, NSPoint(x: group.x, y: group.y - 200)); send(.leftMouseUp, NSPoint(x: group.x, y: group.y - 200)); spin(0.4)
    expect("dropping elsewhere does nothing", got.isEmpty && m.carry == nil)
    m.windowList = .items([WindowItem(id: 7, title: "w", isMinimized: false)]); m.expandedGroup = "g2"; spin(0.3)
    var row: NSPoint?
    for y in stride(from: group.y - 40, to: group.y - 260, by: -6) where row == nil {
        let p = NSPoint(x: size.width / 2, y: y)
        move(p); if m.hovered == .window(7) { row = NSPoint(x: p.x, y: y - 6) }
    }
    expect("hover marks a window of the list", row != nil)
    if let row {
        m.onWindow = { got.append("window \($0)") }
        click(row); expect("click goes to the window", got == ["window 7"])
        send(.leftMouseDown, row); send(.leftMouseDragged, tile(1)); send(.leftMouseUp, NSPoint(x: size.width / 2, y: tile(0).y))
        expect("one window can be carried", got == ["full g2 7 2"])
        m.carryBack(); spin(0.4)
    }
    m.expandedGroup = nil; spin(0.2)
}
click(NSPoint(x: 60, y: 60)); expect("click outside closes", got == ["close click outside"])
window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                  characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
expect("Escape closes", got == ["close escape"])

// Quick show, hide, show: the end of the old fade must not take the new panel away.
func show() { overview.place(place, reason: "test", takesKeyboard: false) }
overview.hide("test"); spin(0.1); show(); spin(0.4)
expect("shown again during the fade stays", overview.isOpen && overview.window.isVisible && m.visible)
for _ in 0..<5 { overview.hide("test"); show() }
spin(0.4); expect("quick toggling ends shown", overview.window.isVisible && m.visible)
show(); overview.hide("test"); spin(0.4)
expect("two shows and one hide end hidden", !overview.isOpen && !overview.window.isVisible)
// A panel that is not on the screen is replaced, and only a panel that is open.
var broken = true
overview.host.problem = { _, _ in broken ? "test" : nil }
let first = overview.window
said = []; show(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { broken = false }; spin(0.4)
expect("invisible panel is replaced", overview.window !== first && !first.isVisible && overview.window.isVisible && said.filter { $0.contains("making a new") }.count == 1)
let second = overview.window
broken = true; overview.hide("test"); spin(0.8); expect("a hidden panel is left alone", overview.window === second)
said = []; show(); spin(0.9)
expect("at most two new panels for one show", said.filter { $0.contains("making a new") }.count == 2 && said.contains { $0.contains("NOT VISIBLE after 600") })
overview.hide("test"); spin(0.3)
// Two overviews at once and a busy main thread: the window server learns of them late, and nothing is made anew.
let other = OverviewPanel(), elsewhere = NSRect(x: -20000, y: -30000, width: 3008, height: 1692)
other.model.tiles = m.tiles
for p in [overview, other] { p.host.problem = PanelHost.missing; p.host.log = { said.append($0) } }
said = []
for busy in [0.0, 0.04, 0.08, 0.15] {
    let kept = [overview.window, other.window]
    show(); other.place(elsewhere, reason: "test", takesKeyboard: false)
    Thread.sleep(forTimeInterval: busy); spin(0.8)
    expect("late is not missing, busy for \(Int(busy * 1000)) ms", kept[0] === overview.window && kept[1] === other.window && PanelHost.missing(overview.window, place) == nil && PanelHost.missing(other.window, elsewhere) == nil)
    overview.hide("test"); other.hide("test"); spin(0.3)
}
expect("no panel was missed", !said.contains { $0.contains("NOT VISIBLE") })
// One that the window server never hears of is still replaced, only later.
overview.host.problem = { _, _ in broken ? "test" : nil }; overview.host.isKnown = { _ in false }
said = []; broken = true; let lost = overview.window; show(); spin(0.1)
expect("unknown at first is left alone", overview.window === lost)
spin(0.15); broken = false; expect("unknown for longer is replaced", overview.window !== lost)
spin(0.6); overview.host.isKnown = PanelHost.isListed; overview.hide("test"); spin(0.3)
let t0 = ProcessInfo.processInfo.systemUptime
let strip = StripPanel(); strip.model.tiles = m.tiles
strip.place(NSRect(x: -20000, y: -20000, width: 1600, height: 270), reason: "test")
print("a new strip panel takes", Int((ProcessInfo.processInfo.systemUptime - t0) * 1000), "ms")
strip.host.problem = { _, _ in nil }
strip.hide("test"); strip.place(NSRect(x: -20000, y: -20000, width: 1600, height: 270), reason: "test"); spin(0.4)
expect("strip survives hide and show", strip.host.window.isVisible)
strip.hide("test"); spin(0.3); expect("strip hides", !strip.host.window.isVisible)
// The pointer never changes the mark of the current app.
m.carryBack(); m.paletteTile = nil; m.expandedGroup = nil; m.working = nil; m.hovered = nil; m.current = 0
show(); spin(0.8)
func picture(of i: Int) -> Data {
    let v = overview.window.contentView!, p = tile(i)
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    let k = CGFloat(rep.pixelsWide) / v.bounds.width
    let part = rep.cgImage!.cropping(to: CGRect(x: (p.x - 78) * k, y: (v.bounds.height - p.y - 78) * k, width: 156 * k, height: 156 * k))!
    return NSBitmapImageRep(cgImage: part).tiffRepresentation!
}
func area(_ i: Int) -> NSView? { overview.window.contentView?.hitTest(tile(i)) }
func pointer(_ i: Int, _ on: Bool) {
    let e = NSEvent.mouseEvent(with: .mouseMoved, location: tile(i), modifierFlags: [], timestamp: 0, windowNumber: overview.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    if on { area(i)?.mouseMoved(with: e) } else { area(i)?.mouseExited(with: e) }
}
let quiet = picture(of: 0), plainTile = picture(of: 2)
var steady = true, currents: [Int] = [], hovers: [OverviewModel.Target?] = []
let watching = [m.$current.dropFirst().sink { currents.append($0) }, m.$hovered.dropFirst().sink { hovers.append($0) }]
for i in [2, 3, 2] {
    pointer(i, true)
    for _ in 0..<5 { spin(0.05); if picture(of: 0) != quiet { steady = false } }
    if i == 2 { expect("the hovered tile is marked", picture(of: 2) != plainTile) }
    pointer(i, false); spin(0.03)        // the gap between two tiles
    if picture(of: 0) != quiet { steady = false }
}
expect("crossing a gap does not blink", hovers == [.tile("c"), .tile("d"), .tile("c")])
spin(0.4); expect("off the tiles nothing is marked by the pointer", m.hovered == nil && picture(of: 2) == plainTile && picture(of: 0) == quiet)
expect("hover never changes the current mark", steady && currents.isEmpty)
pointer(0, true); spin(0.3); expect("the pointer's mark shows on the current tile too", picture(of: 0) != quiet && m.current == 0)
pointer(0, false); spin(0.4); expect("and leaves the current mark as it was", picture(of: 0) == quiet)
watching.forEach { $0.cancel() }
// Two displays: the second is smaller, to the left of the first and lower, so its coordinates differ in both directions.
let far = NSRect(x: place.minX - 1200, y: place.minY - 90, width: 1200, height: 780)
let there = OverviewPanel(), n = there.model, link = OverviewLink()
there.host.problem = { w, _ in w.isVisible ? nil : "test" }
func colored(_ c: NSColor) -> NSImage { NSImage(size: NSSize(width: 256, height: 256), flipped: false) { r in c.setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 20, dy: 20), xRadius: 50, yRadius: 50).fill(); return true } }
let colors: [String: NSColor] = ["a": .systemRed, "b": .systemOrange, "c": .systemGreen, "d": .systemPurple, "x": .systemTeal, "y": .systemPink, "g1": .systemYellow, "g2": .systemBrown, "h1": .systemIndigo]
func named(_ id: String) -> TileModel { TileModel(id: id, name: "App \(id.uppercased())", icon: colored(colors[id]!), tint: RGB(0.4, 0.45, 0.55)) }
func box(_ id: String, _ count: Int) -> GroupModel { GroupModel(id: id, name: "App \(id.uppercased())", icon: colored(colors[id]!), count: count) }
func reset() {
    for x in [m, n] { x.finishWorking(); x.isTravelling = false; x.uncover(); x.carryBack(); x.hovered = nil; x.expandedGroup = nil }
    m.tiles = ["a", "b", "c", "d"].map(named); m.groups = [box("g1", 1), box("g2", 2)]; m.current = 0
    n.tiles = ["x", "y"].map(named); n.groups = [box("h1", 1)]; n.current = 0
    spin(0.45); got = []
}
m.displayName = "Large"; n.displayName = "Small"; m.joinable = { _ in [] }
n.onTile = { got.append("there tile " + $0) }; n.onClose = { got.append("there close " + $0) }
var accepts = true, refused: [String] = []
link.onRefused = { refused.append("\($0.id) \($1)") }
link.onMove = { got.append("move \($0.id) \($0.window.map(String.init) ?? "-") \($0.isTile) \($1)>\($2) \($3)"); return accepts }
there.place(far, reason: "test", takesKeyboard: false)
link.members = [.init(model: m, id: "L", frame: place), .init(model: n, id: "S", frame: far)]
reset()
/// Window coordinates of the first panel for a point of the second, given from its middle and top like the drag sees it.
func onFar(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: far.midX + x - place.minX, y: far.maxY - y - place.minY) }
func now(_ type: NSEvent.EventType, _ p: NSPoint, in w: NSWindow? = nil) {
    let w = w ?? overview.window
    app.postEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
    spin(0.06)
}
/// Both panels side by side, as the displays are arranged.
func both(_ name: String) {
    typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let s = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
    let all = place.union(far), c = CGContext(data: nil, width: Int(all.width), height: Int(all.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(gray: 0.35, alpha: 1)); c.fill(CGRect(origin: .zero, size: all.size))
    for (w, f) in [(overview.window, place), (there.window, far)] {
        guard let i = unsafeBitCast(s, to: Capture.self)(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue() else { print("no picture for", name); return }
        let r = f.offsetBy(dx: -all.minX, dy: -all.minY).insetBy(dx: 2, dy: 2)
        c.setFillColor(CGColor(srgbRed: 0.16, green: 0.2, blue: 0.27, alpha: 1)); c.fill(r); c.draw(i, in: r)
    }
    try? NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "build/samples/\(name).png"))
}
both("displays-open")
now(.leftMouseDown, NSPoint(x: far.width / 2 - 83, y: far.height - 60 - 16 - 78), in: there.window); now(.leftMouseUp, NSPoint(x: far.width / 2 - 83, y: far.height - 60 - 16 - 78), in: there.window)
expect("a click in the second overview goes to its app", got == ["there tile x"])
now(.leftMouseDown, tile(1)); now(.leftMouseDragged, tile(0)); now(.leftMouseDragged, NSPoint(x: 40, y: tile(0).y))
expect("near the edge a part already shows on the other display", n.guest != nil && n.gap == nil && n.guest?.place == nil); spin(0.3); both("displays-drag-edge")
let c1 = n.guest!.center, real = NSPoint(x: tile(1).x + (40 - tile(1).x), y: tile(1).y)
expect("both halves are in one place", abs(far.midX + c1.x - (place.minX + real.x)) < 1 && abs(far.maxY - c1.y - (place.minY + real.y)) < 1)
now(.leftMouseDragged, onFar(0, 150)); spin(0.3)
expect("over the other row a gap opens there, and the first row is still", n.gap == 1 && m.gap == nil && m.join == nil && n.isFrozen && m.isFrozen); both("displays-drag-row")
now(.leftMouseDragged, onFar(590, 150)); expect("far to the right of the row is its end", n.gap == 2)
now(.leftMouseDragged, onFar(-590, 150)); expect("far to the left its start", n.gap == 0)
now(.leftMouseDragged, onFar(100, 600)); spin(0.3); expect("below the row it becomes a window", n.guest?.place == .below && n.gap == nil); both("displays-drag-below")
now(.leftMouseDragged, tile(2)); expect("back home the other display lets go", n.guest == nil && !n.isFrozen)
now(.leftMouseUp, tile(2)); spin(0.2); expect("and a drop here reorders as ever", got == ["order acbd"])
now(.leftMouseDown, tile(1)); now(.leftMouseDragged, onFar(0, 150)); now(.leftMouseUp, onFar(0, 150))
expect("dropped in the other row", got == ["move b - true L>S row(1)"] && n.guest == nil && !m.isReordering)
m.depart(.init(id: "b", window: nil, isTile: true)); n.arrive(named("b"), at: .row(1), "Moving App B to Small…  Click to stop."); spin(0.7)
expect("shown there at once, gone here", m.tiles.map(\.id) == ["a", "c", "d"] && n.tiles.map(\.id) == ["x", "b", "y"] && m.isCovered && n.isCovered && n.isFrozen && m.isFrozen); both("displays-moving")
now(.leftMouseDown, tile(1)); now(.leftMouseDragged, onFar(0, 150)); now(.leftMouseUp, onFar(0, 150)); expect("one move at a time", got.isEmpty)
reset()
now(.leftMouseDown, tile(1)); now(.leftMouseDragged, onFar(0, 600)); now(.leftMouseUp, onFar(0, 600)); expect("dropped below the other row", got == ["move b - true L>S below"])
accepts = false
now(.leftMouseDown, tile(1)); now(.leftMouseDragged, onFar(0, 150)); now(.leftMouseUp, onFar(0, 150)); spin(0.4)
expect("refused, it goes back", got.count == 1 && !m.isFrozen && !n.isFrozen && m.tiles.count == 4)
accepts = true; got = []
m.tiles[2] = TileModel(pair: pairID, ["x", "c"].map { .init(id: $0, name: $0, icon: icon, tint: RGB(0.5, 0.5, 0.5)) }); spin(0.3)
now(.leftMouseDown, tile(2)); now(.leftMouseDragged, onFar(0, 150)); expect("two joined apps find no gap", n.gap == nil && n.guest?.refusal != nil)
now(.leftMouseUp, onFar(0, 150)); spin(0.3); expect("and the reason is shown where they were dropped", got.isEmpty && n.notice?.text.hasPrefix("Split") == true && !m.isFrozen && refused == ["\(pairID) pair"])
reset()
link.movesPairs = { true }
m.tiles[2] = TileModel(pair: pairID, ["x", "c"].map { .init(id: $0, name: $0, icon: icon, tint: RGB(0.5, 0.5, 0.5)) }); spin(0.3)
now(.leftMouseDown, tile(2)); now(.leftMouseDragged, onFar(0, 150)); expect("two joined apps move as one where macOS can do it", n.gap == 1 && n.guest?.refusal == nil)
now(.leftMouseDragged, onFar(0, 600)); expect("but only in the row", n.guest?.place == nil && n.guest?.refusal != nil)
now(.leftMouseDragged, onFar(0, 150)); now(.leftMouseUp, onFar(0, 150)); expect("and are dropped there", got == ["move \(pairID) - true L>S row(1)"])
reset()
var asked = 0
link.joinable = { i, a, b in asked += 1; return i.isTile && i.id == "b" && a == "L" && b == "S" ? ["y"] : [] }
now(.leftMouseDown, tile(1)); now(.leftMouseDragged, onFar(60, 150)); spin(0.25)
expect("an app of the other display can be joined", n.join?.tile == "y" && n.join?.side == .left && n.gap == nil && asked == 1); both("displays-drag-join")
now(.leftMouseDragged, onFar(110, 150)); expect("the half follows the pointer", n.join?.side == .right)
now(.leftMouseDragged, onFar(-83, 150)); spin(0.2); expect("an app that cannot takes no mark", n.join == nil && n.gap != nil)
now(.leftMouseDragged, tile(1)); expect("back home nothing is marked", n.join == nil && n.guest == nil && m.join == nil)
now(.leftMouseDragged, onFar(110, 150)); now(.leftMouseUp, onFar(110, 150)); expect("dropped before the mark, it goes beside it", got == ["move b - true L>S row(2)"] && n.join == nil)
reset()
now(.leftMouseDown, tile(1)); now(.leftMouseDragged, onFar(110, 150)); spin(0.25); now(.leftMouseUp, onFar(110, 150))
expect("dropped on the mark, it joins", got == ["move b - true L>S join(\"y\", SwoopbarCore.PairSide.right)"] && n.join == nil && n.guest == nil)
n.joinsFast = true; m.depart(.init(id: "b", window: nil, isTile: true)); n.arrive(named("b"), at: .join("y", .right), "Joining both apps on Small…  Click to stop."); spin(0.5)
expect("one tile for both at once, gone here", m.tiles.map(\.id) == ["a", "c", "d"] && n.tiles.map(\.id) == ["x", TileID.of(["b", "y"])!] && n.tiles[1].parts.map(\.id) == ["y", "b"] && n.isCovered && n.isFrozen); both("displays-joining")
reset(); link.joinable = { _, _, _ in [] }; n.joinsFast = false
var boxAt: NSPoint?
for y in stride(from: size.height - 270, to: size.height - 460, by: -10) where boxAt == nil {
    let p = NSPoint(x: size.width / 2 - 90, y: y)
    overview.window.contentView?.hitTest(p)?.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: overview.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!); spin(0.05)
    if m.hovered == .group("g1") { boxAt = NSPoint(x: p.x, y: y - 20) }
}
if let boxAt {
    now(.leftMouseDown, boxAt); now(.leftMouseDragged, onFar(40, 500)); spin(0.3); expect("a window can be carried over", n.guest?.place == .below && m.carry != nil); both("displays-window-below")
    now(.leftMouseUp, onFar(40, 500)); expect("and dropped there", got == ["move g1 - false L>S below"] && m.carry == nil)
    m.depart(.init(id: "g1", window: nil, isTile: false)); n.arrive(named("g1"), at: .below, "Moving…"); spin(0.3)
    expect("shown below there at once", m.groups.map(\.id) == ["g2"] && n.groups.map(\.id) == ["g1", "h1"]); reset()
    now(.leftMouseDown, boxAt); now(.leftMouseDragged, onFar(0, 150)); now(.leftMouseUp, onFar(0, 150)); expect("or into its row", got == ["move g1 - false L>S row(1)"])
    m.carryBack(); spin(0.4); got = []
} else { expect("a window group is there", false) }
now(.leftMouseDown, tile(1)); now(.leftMouseDragged, onFar(0, 150)); link.members = []; spin(0.1)
expect("a display that goes away ends the drag there", n.guest == nil && !n.isFrozen)
now(.leftMouseUp, tile(1)); spin(0.3); expect("and nothing moves", got.isEmpty && !m.isFrozen)
// Above and to the right, with a gap of nothing between them.
for (name, f, p) in [("above", NSRect(x: place.minX + 200, y: place.maxY, width: 1000, height: 700), CGPoint(x: 0, y: 150)), ("right", NSRect(x: place.maxX, y: place.minY + 300, width: 900, height: 1600), CGPoint(x: -300, y: 700))] {
    there.place(f, reason: "test", takesKeyboard: false)
    link.members = [.init(model: m, id: "L", frame: place), .init(model: n, id: "S", frame: f)]; reset()
    let to = NSPoint(x: f.midX + p.x - place.minX, y: f.maxY - p.y - place.minY)
    now(.leftMouseDown, tile(3)); now(.leftMouseDragged, to); expect("a display \(name) is reached", n.guest?.place != nil)
    now(.leftMouseUp, to); expect("and takes the drop", got == ["move d - true L>S \(name == "above" ? "row(1)" : "below")"])
}
// Only one overview has the keyboard; giving it to another closes nothing.
got = []; overview.giveUpKeyboard(); overview.window.resignKey(); expect("handing over the keyboard closes nothing", got.isEmpty)
link.members = []; there.hide("test")
m.displayName = nil; spin(0.3)
overview.hide("test"); spin(0.3)
let plain = AppWindow.make("Test", Color.clear.frame(width: 100, height: 100))       // never shown
expect("ordinary windows come to the Space in use", plain.collectionBehavior.contains([.moveToActiveSpace, .fullScreenAuxiliary]) && !plain.collectionBehavior.contains(.canJoinAllSpaces))
print(failed == 0 ? "ALL PASSED" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
