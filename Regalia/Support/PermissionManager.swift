import AppKit
import CoreGraphics

enum PermissionManager {
    static var hasScreenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static func promptAndExplain() {
        _ = CGRequestScreenCaptureAccess()
        let alert = NSAlert()
        alert.messageText = "Regalia needs Screen Recording"
        alert.informativeText = "Regalia captures the screen only when you press its shortcut. Enable Regalia in System Settings → Privacy & Security → Screen & System Audio Recording, then relaunch Regalia."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func report(_ error: Error) {
        NSLog("Regalia capture failed: %@", String(describing: type(of: error)))
    }
}
