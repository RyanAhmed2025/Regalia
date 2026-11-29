import AppKit

enum WindowLevels {
    static let panel = NSWindow.Level.floating
    static let overlay = NSWindow.Level.statusBar
    static let panelAboveOverlay = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    static let flight = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
}
