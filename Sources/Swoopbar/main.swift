import AppKit

let app = NSApplication.shared
#if DEBUG
let arguments = CommandLine.arguments
let delegate: NSApplicationDelegate = arguments.contains("--jump-test") || arguments.contains("--panel-test") || arguments.contains("--window-test") || arguments.contains("--join-test") || arguments.contains("--join-dry") || arguments.contains("--move-test") || arguments.contains("--direct-test") || arguments.contains("--overview-test") || arguments.contains("--ways-test") ? JumpTest() : arguments.contains("--pair-window") ? PairWindowApp() : arguments.contains("--test-window") ? TestWindow() : arguments.contains("--record-touches") ? TouchRecording() : AppDelegate()
app.setActivationPolicy(arguments.contains("--test-window") || arguments.contains("--pair-window") ? .regular : .accessory)
#else
let delegate = AppDelegate()
app.setActivationPolicy(.accessory)
#endif
app.delegate = delegate
app.run()
