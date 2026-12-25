import Foundation

public protocol KeyValueStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}
extension UserDefaults: KeyValueStore {}

/// Everything the app remembers. No window titles.
public final class Preferences {
    private let store: KeyValueStore
    public init(store: KeyValueStore) { self.store = store }

    public var order: [String]? {
        get { store.object(forKey: "tileOrder") as? [String] }
        set { store.set(newValue, forKey: "tileOrder") }
    }
    /// By display; `order` is what a new display starts from.
    public var displayOrders: [String: [String]]? {
        get { store.object(forKey: "tileOrders") as? [String: [String]] }
        set { store.set(newValue, forKey: "tileOrders") }
    }
    public var sensitivity: Int {
        get { min(9, max(1, store.object(forKey: "sensitivity") as? Int ?? 4)) }
        set { store.set(min(9, max(1, newValue)), forKey: "sensitivity") }
    }
    /// The thumb button. Off until chosen, because macOS then asks about Bluetooth.
    public var usesMouse: Bool {
        get { store.object(forKey: "usesMouse") as? Bool ?? false }
        set { store.set(newValue, forKey: "usesMouse") }
    }
    public var wasWelcomed: Bool {
        get { store.object(forKey: "wasWelcomed") as? Bool ?? false }
        set { store.set(newValue, forKey: "wasWelcomed") }
    }
    /// Takes over what was set before the app got its name, once and only into an empty store. True if there was anything.
    public func adoptOldSettings(from old: KeyValueStore?) -> Bool {
        guard let old, order == nil, old.object(forKey: "tileOrder") != nil else { return false }
        for key in ["tileOrder", "tileColors", "tintStrength", "sensitivity", "instantJump", "showsPictures", "usesTrackpad", "trackpadSensitivity"] {
            if let v = old.object(forKey: key) { store.set(v, forKey: key) }
        }
        usesMouse = true        // it was the only way then
        return true
    }
    /// Three fingers on the trackpad. Off until set up, because macOS may use them too.
    public var usesTrackpad: Bool {
        get { store.object(forKey: "usesTrackpad") as? Bool ?? false }
        set { store.set(newValue, forKey: "usesTrackpad") }
    }
    public var trackpadSensitivity: Int {
        get { min(9, max(1, store.object(forKey: "trackpadSensitivity") as? Int ?? 4)) }
        set { store.set(min(9, max(1, newValue)), forKey: "trackpadSensitivity") }
    }
    public var tintStrength: Double {
        get { min(1, max(0, store.object(forKey: "tintStrength") as? Double ?? 0.5)) }
        set { store.set(min(1, max(0, newValue)), forKey: "tintStrength") }
    }
    /// Move without the sliding animation. Works only with the Accessibility permission.
    public var instantJump: Bool {
        get { store.object(forKey: "instantJump") as? Bool ?? true }
        set { store.set(newValue, forKey: "instantJump") }
    }
    /// Tiles show their window. Needs Screen Recording, so it is off until chosen.
    public var showsPictures: Bool {
        get { store.object(forKey: "showsPictures") as? Bool ?? false }
        set { store.set(newValue, forKey: "showsPictures") }
    }
    /// nil means automatic.
    public func color(for id: String) -> Palette? {
        (store.object(forKey: "tileColors") as? [String: String])?[id].flatMap(Palette.init)
    }
    public func setColor(_ color: Palette?, for id: String) {
        var all = store.object(forKey: "tileColors") as? [String: String] ?? [:]
        all[id] = color?.rawValue
        store.set(all, forKey: "tileColors")
    }
}
