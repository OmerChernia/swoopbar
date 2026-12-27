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
// A second display.
m.onElsewhere = { got.append("elsewhere \($0) \($1) \($2)") }
let single = picture(of: 0)
m.displayName = "One"; m.others = [DisplayModel(id: "D2", name: "Two", tiles: Array(m.tiles.prefix(2)), current: 1, groups: [m.groups[0]])]
spin(0.4); expect("a second display moves nothing on the first", picture(of: 0) == single)
var spot: NSPoint?, chipSpot: NSPoint?
for y in stride(from: size.height - 420, to: 20, by: -8) {
    for x in [size.width / 2 - 60, size.width / 2] {
        let p = NSPoint(x: x, y: y)
        overview.window.contentView?.hitTest(p)?.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: overview.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        if spot == nil, m.hovered == .elsewhere(display: "D2", app: m.tiles[0].id, onDesktop: false) { spot = NSPoint(x: x, y: y - 20) }
        if chipSpot == nil, m.hovered == .elsewhere(display: "D2", app: m.groups[0].id, onDesktop: true) { chipSpot = NSPoint(x: x, y: y - 6) }
    }
}
func sendNow(_ type: NSEvent.EventType, _ p: NSPoint) {
    app.postEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overview.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
    spin(0.06)
}
got = []; expect("its tiles and windows are found", spot != nil && chipSpot != nil)
if let spot, let chipSpot {
    sendNow(.leftMouseDown, spot); sendNow(.leftMouseUp, spot); expect("a click goes to the other display", got == ["elsewhere D2 \(m.tiles[0].id) false"])
    sendNow(.leftMouseDown, chipSpot); sendNow(.leftMouseUp, chipSpot); expect("also to a window there", got == ["elsewhere D2 \(m.groups[0].id) true"])
    sendNow(.leftMouseDown, tile(1)); sendNow(.leftMouseDragged, spot); sendNow(.leftMouseUp, spot); spin(0.3)
    expect("a tile dropped on the other display goes back", got.isEmpty && !m.isFrozen)
    sendNow(.leftMouseDown, spot); sendNow(.leftMouseDragged, tile(1)); sendNow(.leftMouseUp, tile(1)); spin(0.3)
    expect("nothing can be dragged from there", got.isEmpty && !m.isFrozen)
}
m.others = []; m.displayName = nil; spin(0.3)
overview.hide("test"); spin(0.3)
let plain = AppWindow.make("Test", Color.clear.frame(width: 100, height: 100))       // never shown
expect("ordinary windows come to the Space in use", plain.collectionBehavior.contains([.moveToActiveSpace, .fullScreenAuxiliary]) && !plain.collectionBehavior.contains(.canJoinAllSpaces))
print(failed == 0 ? "ALL PASSED" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
