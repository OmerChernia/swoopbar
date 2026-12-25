import Foundation

/// The name and id come from Info.plist, the only place that sets them.
public enum AppInfo {
    public static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Swoopbar"
}

/// What System Settings calls the permissions.
public enum Permission {
    public static let control = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "Device Control and Data Access" : "Accessibility"
    public static let screen = "Screen & System Audio Recording"
}
