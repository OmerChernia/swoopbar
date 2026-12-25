import SwiftUI
import SwoopbarCore

public final class SettingsModel: ObservableObject {
    @Published public var tintStrength: Double { didSet { if tintStrength != oldValue { onTint(tintStrength) } } }
    @Published public var sensitivity: Double { didSet { if sensitivity != oldValue { onSensitivity(Int(sensitivity.rounded())) } } }
    @Published public var launchAtLogin: Bool
    @Published public var loginMessage: String?
    @Published public var instantJump = true { didSet { if instantJump != oldValue { onInstant(instantJump) } } }
    @Published public var instantNeedsPermission = false
    @Published public var showsPictures = false { didSet { if showsPictures != oldValue { onPictures(showsPictures) } } }
    @Published public var picturesNeedPermission = false
    @Published public var usesMouse = false { didSet { if usesMouse != oldValue { onMouse(usesMouse) } } }
    public var onMouse: (Bool) -> Void = { _ in }
    @Published public var usesTrackpad = false { didSet { if usesTrackpad != oldValue { onTrackpad(usesTrackpad) } } }
    @Published public var trackpadSensitivity = 4.0 { didSet { if trackpadSensitivity != oldValue { onTrackpadSensitivity(Int(trackpadSensitivity.rounded())) } } }
    /// macOS answers to three fingers as well.
    @Published public var trackpadConflict = false
    public var onTrackpad: (Bool) -> Void = { _ in }
    public var onTrackpadSensitivity: (Int) -> Void = { _ in }
    public var onPictures: (Bool) -> Void = { _ in }
    public var onAskPictures: () -> Void = {}
    public var onInstant: (Bool) -> Void = { _ in }
    public var onTint: (Double) -> Void = { _ in }
    public var onSensitivity: (Int) -> Void = { _ in }
    public var onLaunchAtLogin: (Bool) -> Void = { _ in }
    public init(tintStrength: Double, sensitivity: Int, launchAtLogin: Bool) {
        self.tintStrength = tintStrength; self.sensitivity = Double(sensitivity); self.launchAtLogin = launchAtLogin
    }
}

public struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    public init(model: SettingsModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Use the thumb button (MX Master or M720)", isOn: $model.usesMouse)
                if model.usesMouse { speed($model.sensitivity) }
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Use three fingers on the trackpad", isOn: $model.usesTrackpad)
                if model.usesTrackpad {
                    speed($model.trackpadSensitivity)
                    if model.trackpadConflict {
                        Text("macOS uses three fingers too. In System Settings > Trackpad > More Gestures, set Swipe between spaces to four fingers.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            section("Tile colour") {
                Slider(value: $model.tintStrength, in: 0...1) { EmptyView() } minimumValueLabel: { Text("Off") } maximumValueLabel: { Text("Strong") }
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Instant jumps, without the slide", isOn: $model.instantJump)
                if model.instantJump && model.instantNeedsPermission {
                    Text("Needs \(Permission.control). Ask for it from the \(AppInfo.name) menu in the menu bar.").font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            section("Tile background") {
                option("Colour", on: !model.showsPictures) { model.showsPictures = false }
                option("Picture of the window", on: model.showsPictures) { model.showsPictures = true }
                if model.showsPictures && model.picturesNeedPermission {
                    Text("macOS requires \(Permission.screen) for this. Pictures are small, stay in memory and are never saved or sent. No sound, no video.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Allow…") { model.onAskPictures() }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.onLaunchAtLogin($0) }))
                if let m = model.loginMessage { Text(m).font(.callout).foregroundStyle(.secondary) }
            }
        }
        .padding(26)
        .frame(width: 420, alignment: .leading)
    }
    private func speed(_ value: Binding<Double>) -> some View {
        Slider(value: value, in: 1...9, step: 1) { EmptyView() } minimumValueLabel: { Text("Slow") } maximumValueLabel: { Text("Fast") }
    }
    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.headline); content() }
    }
    private func option(_ title: String, on: Bool, _ choose: @escaping () -> Void) -> some View {
        Button(action: choose) { Label(title, systemImage: on ? "largecircle.fill.circle" : "circle").contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}
