import AppKit

/// A Space of our own that is not one of the user's: it lies above all of them and stays while they change underneath.
/// macOS ties even a panel that "joins all Spaces" to the Space being left: it was gone for some 35 ms at every jump,
/// and slid in with the desktop when an app left full screen.
/// Private SkyLight calls, looked up at run time. Without them everything works as before.
public final class PanelSpace {
    public static let shared = PanelSpace()
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Void
    private typealias Add = @convention(c) (Int32, UInt64, CFArray, Int32) -> Void
    private typealias Destroy = @convention(c) (Int32, UInt64) -> Int32
    /// Above apps in full screen, below password dialogs (200) and the lock screen (300).
    private static let level: Int32 = 100

    private let connection: Int32, add: Add, hide: Show, destroy: Destroy
    private var id: UInt64

    private init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return nil }
        func f<T>(_ name: String, _ type: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: type) } }
        guard let main = f("SLSMainConnectionID", Connection.self), let create = f("SLSSpaceCreate", Create.self),
              let setLevel = f("SLSSpaceSetAbsoluteLevel", SetLevel.self), let show = f("SLSShowSpaces", Show.self),
              let hide = f("SLSHideSpaces", Show.self), let add = f("SLSSpaceAddWindowsAndRemoveFromSpaces", Add.self),
              let destroy = f("SLSSpaceDestroy", Destroy.self) else { return nil }
        connection = main(); self.add = add; self.hide = hide; self.destroy = destroy
        id = create(connection, 1, 0)
        guard id != 0 else { return nil }
        _ = setLevel(connection, id, Self.level)
        show(connection, [NSNumber(value: id)] as CFArray)
    }
    /// The window must have been ordered in once, or it has no number yet.
    func hold(_ w: NSWindow) {
        guard id != 0, w.windowNumber > 0 else { return }
        add(connection, id, [NSNumber(value: w.windowNumber)] as CFArray, 7)
    }
    /// macOS also removes it when the app ends.
    public func close() {
        guard id != 0 else { return }
        hide(connection, [NSNumber(value: id)] as CFArray)
        _ = destroy(connection, id)
        id = 0
    }
}
