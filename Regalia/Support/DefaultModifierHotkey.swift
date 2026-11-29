import AppKit

/// Detects two right-Option presses while Regalia is in the background.
/// macOS may require Input Monitoring permission for global modifier events.
final class DefaultModifierHotkey {
    private var monitor: Any?
    private var previousPress: TimeInterval?
    var onInvoke: (() -> Void)?
    private(set) var style = "rightOption"

    func configure(style: String) {
        self.style = style
        previousPress = nil
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self else { return }
            let keyCode: UInt16 = self.style == "rightCommand" ? 54 : 61
            let modifier: NSEvent.ModifierFlags = self.style == "rightCommand" ? .command : .option
            guard event.keyCode == keyCode, event.modifierFlags.contains(modifier) else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if let previous = self.previousPress, now - previous <= 0.4 {
                self.previousPress = nil
                DispatchQueue.main.async { self.onInvoke?() }
            } else {
                self.previousPress = now
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        previousPress = nil
    }

    deinit { stop() }
}
