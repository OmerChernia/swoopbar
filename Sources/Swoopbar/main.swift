import AppKit

let app = NSApplication.shared
let arguments = CommandLine.arguments
let delegate: NSApplicationDelegate = arguments.contains("--jump-test") || arguments.contains("--panel-test") || arguments.contains("--window-test") ? JumpTest() : arguments.contains("--test-window") ? TestWindow() : arguments.contains("--record-touches") ? TouchRecording() : AppDelegate()
app.delegate = delegate
app.setActivationPolicy(arguments.contains("--test-window") ? .regular : .accessory)
app.run()
