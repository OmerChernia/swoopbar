import AppKit
import SwoopbarCore
import SwoopbarUI

/// Menu bar item.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let help = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    var onOverview: () -> Void = {}
    var onSettings: () -> Void = {}
    var onWelcome: () -> Void = {}
    private let instant = NSMenuItem(title: "Allow Instant Jumps…", action: nil, keyEquivalent: "")
    private let instantHelp = NSMenuItem(title: "Skips the macOS slide. Needs \(Permission.control).", action: nil, keyEquivalent: "")
    /// True while instant jumps are on but not allowed yet.
    var needsPermission: () -> Bool = { false }
    var onPermission: () -> Void = {}

    override init() {
        super.init()
        item.button?.image = MenuBarIcon.image()
        item.button?.setAccessibilityLabel(AppInfo.name)
        let menu = NSMenu()
        menu.autoenablesItems = false
        status.isEnabled = false; help.isEnabled = false
        menu.addItem(status); menu.addItem(help); menu.addItem(.separator())
        instant.target = self; instant.action = #selector(permission); instantHelp.isEnabled = false
        menu.addItem(instant); menu.addItem(instantHelp)
        menu.delegate = self
        add(menu, "Open Overview", #selector(overview))
        add(menu, "Settings…", #selector(settings))
        add(menu, "Set Up…", #selector(welcome))
        menu.addItem(.separator())
        add(menu, "Quit \(AppInfo.name)", #selector(quit))
        item.menu = menu
        update(mouse: nil, trackpad: false)
    }
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        menu.addItem(i)
    }

    /// `mouse` is nil while the thumb button is not in use.
    func update(mouse: ThumbButtonSource.State?, trackpad: Bool) {
        let (line, tip): (String, String) = switch mouse {
        case nil where trackpad: ("Trackpad ready. Slide three fingers.", "")
        case nil: ("No input chosen yet", "Choose the mouse or the trackpad in Set Up.")
        case .starting: ("Starting…", "")
        case .listening: ("Mouse connected. Hold the thumb button.", "")
        case .searching: ("Mouse not found", "Move the mouse, or turn it off and on. It must be an MX Master or M720, connected over Bluetooth.")
        case .noOptions: ("Logi Options+ is not running", "Open Logi Options+. The thumb button cannot be read without it.")
        case .bluetoothOff: ("Bluetooth is off", "Turn on Bluetooth to connect to the mouse.")
        case .noPermission: ("Bluetooth is not allowed", "Allow \(AppInfo.name) in System Settings > Privacy & Security > Bluetooth.")
        }
        status.title = line
        help.title = tip
        help.isHidden = tip.isEmpty
        item.button?.appearsDisabled = mouse != .listening && !trackpad
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        let needed = needsPermission()
        instant.isHidden = !needed; instantHelp.isHidden = !needed
    }
    @objc private func permission() { onPermission() }
    @objc private func overview() { onOverview() }
    @objc private func welcome() { onWelcome() }
    @objc private func settings() { onSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}
