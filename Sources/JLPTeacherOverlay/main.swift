import AppKit

// A menu-bar app (LSUIElement): no Dock icon, no main window.
// JLP_OVERLAY_REGULAR=1 shows it in the Dock (used to check it with screen tools during testing).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(ProcessInfo.processInfo.environment["JLP_OVERLAY_REGULAR"] == "1" ? .regular : .accessory)
app.run()
