import AppKit

let app = NSApplication.shared
#if DEBUG
let arguments = CommandLine.arguments
let delegate: NSApplicationDelegate = arguments.contains("--jump-test") || arguments.contains("--panel-test") || arguments.contains("--window-test") ? JumpTest() : arguments.contains("--test-window") ? TestWindow() : arguments.contains("--record-touches") ? TouchRecording() : AppDelegate()
app.setActivationPolicy(arguments.contains("--test-window") ? .regular : .accessory)
#else
let delegate = AppDelegate()
app.setActivationPolicy(.accessory)
#endif
app.delegate = delegate
app.run()
