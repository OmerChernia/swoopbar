import SwiftUI
import SwoopbarCore

public final class WelcomeModel: ObservableObject {
    @Published public var mouseOn = false
    @Published public var trackpadOn = false
    @Published public var trackpadConflict = false
    @Published public var controlOn = false
    @Published public var picturesOn = false
    @Published var skipped: Set<String> = []
    public var onMouse: () -> Void = {}
    public var onTrackpad: () -> Void = {}
    public var onControl: () -> Void = {}
    public var onPictures: () -> Void = {}
    public var onDone: () -> Void = {}
    public init() {}
}

/// What the app does, how to set it up, and each permission with its reason. Every part can wait.
public struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel
    public init(model: WelcomeModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Hold, slide, let go.").font(.system(size: 26, weight: .bold))
                Text("\(AppInfo.name) shows your full-screen apps in a bar. Slide to the one you want and let go to land there. A short click or tap opens the overview.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            heading("Choose how to hold it")
            card("mouse", "computermouse", "MX Master or M720 thumb button", "Needs Bluetooth, to read the button. No commands are sent to the mouse.", on: model.mouseOn, button: "Use Mouse", model.onMouse) {
                steps(["In Logi Options+, open your mouse and choose the thumb button.",
                       "Pick Gestures > Custom, and set the click and all four directions to Do Nothing.",
                       "Do the same for every app that has its own profile there, such as Chrome or Safari."])
            }
            card("trackpad", "rectangle.and.hand.point.up.left", "Trackpad", "Slide three fingers sideways, or tap with three. Needs no mouse and no Bluetooth.", on: model.trackpadOn, button: "Use Trackpad", model.onTrackpad) {
                if model.trackpadConflict {
                    steps(["macOS uses three fingers too. In System Settings > Trackpad > More Gestures, set Swipe between spaces to four fingers."])
                }
            }
            heading("Optional")
            card("control", "bolt", "Instant jumps and window buttons", "Skips the macOS slide, and lets the overview list, close and minimise windows. macOS calls this permission \(Permission.control). It is a broad one, so \(AppInfo.name) works without it too.",
                 on: model.controlOn, button: "Allow…", model.onControl) {}
            card("pictures", "photo.on.rectangle", "Pictures of your windows", "Shows each app's window on its tile. macOS calls this permission \(Permission.screen). Pictures stay in memory and are never saved or sent. No sound, no video.",
                 on: model.picturesOn, button: "Allow…", model.onPictures) {}
            HStack {
                Text("\(AppInfo.name) makes no network connections.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { model.onDone() }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 600, alignment: .leading)
    }
    private func heading(_ s: String) -> some View { Text(s).font(.headline).padding(.top, 2) }

    private func card(_ id: String, _ symbol: String, _ title: String, _ why: String, on: Bool, button: String, _ action: @escaping () -> Void,
                      @ViewBuilder _ more: () -> some View) -> some View {
        let skipped = model.skipped.contains(id) && !on
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(Color.stripBlue).frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).fontWeight(.semibold)
                if !skipped {
                    Text(why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    more()
                }
            }
            Spacer(minLength: 8)
            if on { Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            else {
                VStack(alignment: .trailing, spacing: 6) {
                    Button(button, action: action)
                    if !skipped { Button("Not Now") { model.skipped.insert(id) }.buttonStyle(.plain).font(.callout).foregroundStyle(.secondary) }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.primary.opacity(0.05)))
    }
    private func steps(_ all: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(all.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if all.count > 1 { Text("\(i + 1).").monospacedDigit() }
                    Text(s).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.font(.callout)
    }
}
