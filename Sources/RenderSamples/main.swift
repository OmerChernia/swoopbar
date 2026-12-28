// Draws the views to PNG files with sample data. Shows no window and needs no permission.
import AppKit
import SwiftUI
import SwoopbarCore
import SwoopbarUI

let folder = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/samples")
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
_ = NSApplication.shared
let catalog = AppCatalog()

func render(_ view: some View, _ name: String, _ size: CGSize, dark: Bool = true, colors: [Color]) {
    let background = LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(background)
        .environment(\.isSampleRendering, true).environment(\.colorScheme, dark ? .dark : .light))
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    host.frame = CGRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)   // never shown
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
}
let green: [Color] = [Color(red: 0.35, green: 0.5, blue: 0.1), Color(red: 0.02, green: 0.15, blue: 0.2)]
let light: [Color] = [.white, Color(white: 0.9)]

func tiles(_ ids: [String]) -> [TileModel] {
    ids.map { TileModel(id: $0, name: catalog.name($0), icon: catalog.icon($0), tint: catalog.automaticColor($0)) }
}
let fixed = tiles([AppID.desktop, "com.apple.Safari", "com.apple.mail", "com.apple.iCal", "com.apple.Notes", "com.apple.Music", "com.apple.Photos", "com.apple.Maps", "com.apple.Terminal"])

func strip(_ t: [TileModel], _ selected: Int, _ screen: CGFloat, _ strength: Double) -> StripView {
    let m = StripModel()
    m.tiles = t; m.current = 2; m.selected = selected; m.visible = true; m.tintOpacity = TintStrength.opacity(strength)
    m.tileWidth = StripLayout.tileWidth(count: t.count, screenWidth: screen)
    return StripView(model: m)
}
render(strip(fixed, 4, 2560, 0.5), "strip", CGSize(width: 1700, height: 260), colors: green)
render(strip(fixed, 4, 2560, 0.5), "strip-light", CGSize(width: 1700, height: 260), dark: false, colors: light)
render(strip(fixed, 0, 2560, 0), "strip-no-tint", CGSize(width: 1700, height: 260), colors: green)
let extra = tiles(["com.apple.finder", "com.apple.TextEdit", "com.apple.Preview", "com.apple.reminders", "com.apple.podcasts", "com.apple.calculator", "com.apple.freeform", "com.apple.MobileSMS"])
render(strip(fixed + extra, 12, 1440, 0.5), "strip-many", CGSize(width: 1440, height: 200), colors: green)

/// A made-up window, not a real one.
func fakeWindow(_ i: Int) -> NSImage {
    let dark = i % 3 != 1, bar = [NSColor.systemOrange, .systemBlue, .systemGreen, .systemPurple][i % 4]
    return NSImage(size: NSSize(width: 512, height: 288), flipped: true) { r in
        (dark ? NSColor(white: 0.12, alpha: 1) : .white).setFill(); r.fill()
        (dark ? NSColor(white: 0.2, alpha: 1) : NSColor(white: 0.92, alpha: 1)).setFill(); NSRect(x: 0, y: 0, width: 110, height: 288).fill()
        for n in 0..<16 {
            (n % 5 == i % 5 ? bar : dark ? NSColor(white: 0.65, alpha: 1) : NSColor(white: 0.35, alpha: 1)).setFill()
            NSRect(x: 130 + (n % 3) * 18, y: 20 + n * 16, width: 90 + (n * 73 + i * 41) % 230, height: 7).fill()
        }
        return true
    }
}
let pictured = fixed.enumerated().map { i, t in TileModel(id: t.id, name: t.name, icon: t.icon, tint: t.tint, picture: fakeWindow(i)) }
render(strip(pictured, 4, 2560, 0.41), "strip-pictures", CGSize(width: 1700, height: 260), colors: green)
render(strip(pictured, 4, 2560, 0.41), "strip-pictures-light", CGSize(width: 1700, height: 260), dark: false, colors: light)

// Split View: two apps on one tile, and the apps that wait on the desktop.
func splitTiles(pictures: Bool) -> [TileModel] {
    func part(_ t: TileModel, _ i: Int) -> TileModel.Part { .init(id: t.id, name: t.name, icon: t.icon, tint: t.tint, picture: pictures ? fakeWindow(i) : nil) }
    var t = pictures ? pictured : fixed
    let here = ["com.apple.finder", "com.apple.TextEdit", "com.apple.Preview"].map(catalog.icon)
    t[0] = TileModel(id: t[0].id, name: t[0].name, icon: t[0].icon, tint: t[0].tint, picture: t[0].picture, smallIcons: here, more: 3)
    t[2] = TileModel(pair: TileID.of([t[2].id, t[3].id])!, [part(t[2], 1), part(t[3], 2)])
    t.remove(at: 3)
    return t
}
for dark in [true, false] {
    let end = dark ? "" : "-light", colors = dark ? green : light, size = CGSize(width: 1700, height: 260)
    render(strip(splitTiles(pictures: false), 4, 2560, 0.5), "strip-split" + end, size, dark: dark, colors: colors)
    render(strip(splitTiles(pictures: true), 4, 2560, 0.41), "strip-split-pictures" + end, size, dark: dark, colors: colors)
    let o = OverviewModel()
    o.tiles = splitTiles(pictures: false); o.current = 2; o.visible = true; o.tintOpacity = TintStrength.opacity(0.5); o.hovered = .tile(o.tiles[2].id)
    o.groups = ["com.apple.finder", "com.apple.TextEdit", "com.apple.Preview"].map { GroupModel(id: $0, name: catalog.name($0), icon: catalog.icon($0), count: 1) }
    render(OverviewView(model: o), "overview-split" + end, CGSize(width: 1800, height: 600), dark: dark, colors: colors)
}
for dark in [true, false] {
    let o = OverviewModel()
    o.tiles = fixed; o.current = 1; o.visible = true; o.tintOpacity = TintStrength.opacity(0.5)
    o.showJoin(.init(tile: "com.apple.Notes", side: .right, icon: catalog.icon("com.apple.Safari")))
    o.offersJoining = true
    render(OverviewView(model: o), "overview-join" + (dark ? "" : "-light"), CGSize(width: 1800, height: 420), dark: dark, colors: dark ? green : light)
    o.finishWorking()
    o.tiles = pictured
    o.startJoining("com.apple.Safari", to: "com.apple.Notes", .right, "Joining both apps on one screen…  Click to stop.")
    render(OverviewView(model: o), "overview-joining" + (dark ? "" : "-light"), CGSize(width: 1800, height: 420), dark: dark, colors: dark ? green : light)
}
render(strip(splitTiles(pictures: false) + extra, 12, 1440, 0.5), "strip-split-many", CGSize(width: 1440, height: 200), colors: green)

let o = OverviewModel()
o.tiles = fixed; o.current = 2; o.visible = true; o.tintOpacity = TintStrength.opacity(0.5)
o.groups = ["com.apple.finder", "com.apple.Preview", "com.apple.Terminal", "com.apple.TextEdit", "com.apple.Photos"].enumerated().map {
    GroupModel(id: $1, name: catalog.name($1), icon: catalog.icon($1), count: $0 == 0 ? 2 : 1, isDimmed: $0 == 4) }
render(OverviewView(model: o), "overview", CGSize(width: 1800, height: 900), colors: green)
for (name, on) in [("other", "com.apple.Notes"), ("current", "com.apple.mail")] {
    o.hovered = .tile(on)
    render(OverviewView(model: o), "overview-hover-\(name)", CGSize(width: 1800, height: 360), colors: green)
    o.tiles = pictured
    render(OverviewView(model: o), "overview-hover-\(name)-pictures", CGSize(width: 1800, height: 360), dark: false, colors: light)
    o.tiles = fixed
}
o.hovered = nil
render(OverviewView(model: o), "overview-hover-none", CGSize(width: 1800, height: 360), colors: green)
o.tiles = pictured; o.current = 1       // a light window
render(OverviewView(model: o), "overview-hover-none-pictures", CGSize(width: 1800, height: 360), dark: false, colors: light)
o.tiles = fixed; o.current = 2
o.paletteTile = "com.apple.Notes"
o.expandedGroup = "com.apple.finder"
o.windowList = .items([WindowItem(id: 0, title: "Documents", isMinimized: false), WindowItem(id: 1, title: "Downloads", isMinimized: true)])
render(OverviewView(model: o), "overview-palette-list", CGSize(width: 1800, height: 900), colors: green)
o.paletteTile = nil; o.windowList = .needsPermission
render(OverviewView(model: o), "overview-permission", CGSize(width: 1800, height: 900), colors: green)
o.expandedGroup = nil
o.carryBack(.init("This window has no full screen."))
render(OverviewView(model: o), "overview-notice", CGSize(width: 1800, height: 900), colors: green)
o.carryBack(.init("Opening a window in full screen needs \(Permission.control).", offersPermission: true))
render(OverviewView(model: o), "overview-notice-permission", CGSize(width: 1800, height: 900), colors: green)
// Two displays, each with an overview of its own.
o.carryBack(); o.paletteTile = nil; o.windowList = .loading; o.tiles = Array(fixed[0..<7]); o.current = 2
o.displayName = "Studio Display"
render(OverviewView(model: o), "overview-first-display", CGSize(width: 1800, height: 1000), colors: green)
let there = tiles([AppID.desktop, "com.apple.Maps", "com.apple.Terminal"]), second = OverviewModel()
second.tiles = there; second.current = 1; second.visible = true; second.tintOpacity = o.tintOpacity; second.screenWidth = 1440
second.displayName = "Built-in Retina Display"; second.groups = Array(o.groups[1...2])
render(OverviewView(model: second), "overview-second-display", CGSize(width: 1440, height: 900), dark: false, colors: light)
render(HStack(alignment: .bottom, spacing: 24) {
    OverviewView(model: second).frame(width: 1200, height: 680).clipped()
    OverviewView(model: o).frame(width: 1600, height: 800).clipped()
}, "overview-two-displays", CGSize(width: 2824, height: 800), colors: green)
render(strip(there, 1, 1440, 0.5), "strip-second-display", CGSize(width: 1440, height: 260), colors: green)
for dark in [true, false] {
    render(SettingsView(model: SettingsModel(tintStrength: 0.5, sensitivity: 4, launchAtLogin: false)), dark ? "settings-dark" : "settings",
           CGSize(width: 420, height: 420), dark: dark, colors: dark ? [Color(white: 0.15)] : light)
}
let withPictures = SettingsModel(tintStrength: 0.5, sensitivity: 4, launchAtLogin: false)
withPictures.showsPictures = true; withPictures.picturesNeedPermission = true
render(SettingsView(model: withPictures), "settings-pictures", CGSize(width: 420, height: 560), colors: [Color(white: 0.15)])
let first = WelcomeModel(); first.trackpadConflict = true
for dark in [true, false] {
    render(WelcomeView(model: first), dark ? "welcome-dark" : "welcome", CGSize(width: 600, height: 860), dark: dark, colors: dark ? [Color(white: 0.15)] : light)
}
for dark in [true, false] {
    let bar = HStack(spacing: 14) {
        Image(nsImage: MenuBarIcon.image())
        Image(nsImage: MenuBarIcon.image()).opacity(0.4)   // about how macOS dims it with no input
        Image(nsImage: MenuBarIcon.image(size: 144))
    }.foregroundStyle(dark ? .white : .black)
    render(bar, dark ? "menu-bar-dark" : "menu-bar", CGSize(width: 260, height: 170), dark: dark, colors: dark ? [Color(white: 0.15)] : light)
}
print("Wrote samples to \(folder.path)")
