import AppKit
import SwiftUI

enum Brand {
    enum Radius {
        static let panel: CGFloat = 26
        static let content: CGFloat = 18
        static let composer: CGFloat = 20
        static let chip: CGFloat = 10
    }
    static let name = "Regalia"
    static let credit = "Designed & developed by Ryan Ahmed"
    static let mark: NSImage = {
        let image = Bundle.main.url(forResource: "RegaliaMark", withExtension: "svg")
            .flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Regalia")!
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        return image
    }()
    static let violetNS = NSColor(calibratedRed: CGFloat(0x6C) / 255, green: CGFloat(0x5C) / 255,
                                  blue: CGFloat(0xE7) / 255, alpha: 1)
    static let goldNS = NSColor(calibratedRed: CGFloat(0xE8) / 255, green: CGFloat(0xB9) / 255,
                                blue: CGFloat(0x4A) / 255, alpha: 1)
    static var violet: Color { Color(nsColor: violetNS) }
}
