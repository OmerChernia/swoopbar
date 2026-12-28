#if DEBUG       // not proven yet, so only for the test
import Foundation

/// SkyLight has an operation that puts a Space on another display. It is not documented; its shape was read from the class itself on macOS 27.2.
/// Whether macOS accepts it from an ordinary app is what `--carry-test` finds out. The caller checks the result, because it gives none.
enum SpaceCarrier {
    private static let kind: NSObject.Type? = {
        dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        guard let c = NSClassFromString("SLSBridgedMoveManagedSpaceToDisplayIndexOperation") as? NSObject.Type,
              c.instancesRespond(to: create), c.instancesRespond(to: perform),
              let m = class_getInstanceMethod(c, create), let t = method_getTypeEncoding(m), String(cString: t) == "@36@0:8Q16@24I32" else { return nil }
        return c
    }()
    private static let create = NSSelectorFromString("initWithSpaceID:displayIdentifier:index:")
    private static let perform = NSSelectorFromString("performWithWMBridgeDelegate")
    static var isThere: Bool { kind != nil }

    private static func make(_ space: Int, _ display: String, _ index: Int) -> NSObject? {
        guard let kind, space > 0, index >= 0, let blank = class_createInstance(kind, 0) as AnyObject?, let f = class_getMethodImplementation(kind, create) else { return nil }
        typealias Create = @convention(c) (Unmanaged<AnyObject>, Selector, UInt64, NSString, UInt32) -> Unmanaged<AnyObject>?
        // init takes over the object that it is given and returns one that is ours.
        return unsafeBitCast(f, to: Create.self)(Unmanaged.passRetained(blank), create, UInt64(space), display as NSString, UInt32(index))?.takeRetainedValue() as? NSObject
    }
    /// Makes one and reads it back, without asking for anything.
    static var isReadBack: Bool {
        (0..<50).allSatisfy { n in
            guard let o = make(4000 + n, "no display", 3) else { return false }
            return o.value(forKey: "spaceID") as? Int == 4000 + n && o.value(forKey: "displayIdentifier") as? String == "no display" && o.value(forKey: "index") as? Int == 3
        }
    }
    /// False if this macOS does not have it. True says only that it was asked for.
    @MainActor static func move(_ space: Int, to display: String, at index: Int) -> Bool {
        guard let o = make(space, display, index) else { return false }
        _ = o.perform(perform)
        return true
    }
}
#endif
