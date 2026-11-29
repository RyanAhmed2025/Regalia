import AppKit

enum PanelStyle: String, CaseIterable, Codable, Identifiable {
    case rightDrawer, leftDrawer, topDropdown, bottomLiftUp, floatingCard
    var id: String { rawValue }

    func finalFrame(in visible: CGRect, anchor: CGRect? = nil) -> CGRect {
        let margin: CGFloat = 12
        let availableWidth = max(1, visible.width - 2 * margin)
        let availableHeight = max(1, visible.height - 2 * margin)
        switch self {
        case .rightDrawer, .leftDrawer:
            let width = min(availableWidth, min(max(visible.width * 0.32, min(380, availableWidth)), 520))
            let x = self == .rightDrawer ? visible.maxX - width - margin : visible.minX + margin
            return CGRect(x: x, y: visible.minY + margin, width: width, height: availableHeight)
        case .topDropdown, .bottomLiftUp:
            let width = min(availableWidth, 760)
            let height = min(availableHeight, visible.height * 0.5)
            let y = self == .topDropdown ? visible.maxY - height - margin : visible.minY + margin
            return CGRect(x: visible.midX - width / 2, y: y, width: width, height: height)
        case .floatingCard:
            let size = CGSize(width: min(440, availableWidth), height: min(640, availableHeight))
            var origin = CGPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
            if let anchor {
                origin = CGPoint(x: anchor.maxX + 16, y: anchor.midY - size.height / 2)
                if origin.x + size.width > visible.maxX - margin { origin.x = anchor.minX - size.width - 16 }
            }
            origin.x = min(max(origin.x, visible.minX + margin), visible.maxX - size.width - margin)
            origin.y = min(max(origin.y, visible.minY + margin), visible.maxY - size.height - margin)
            return CGRect(origin: origin, size: size)
        }
    }

    func offscreenFrame(from final: CGRect, in visible: CGRect) -> CGRect {
        switch self {
        case .rightDrawer: final.offsetBy(dx: final.width + 40, dy: 0)
        case .leftDrawer: final.offsetBy(dx: -(final.width + 40), dy: 0)
        case .topDropdown: final.offsetBy(dx: 0, dy: final.height + 40)
        case .bottomLiftUp: final.offsetBy(dx: 0, dy: -(final.height + 40))
        case .floatingCard: final.offsetBy(dx: 0, dy: -12)
        }
    }
}

enum PanelLayout {
    static let inset: CGFloat = 16
    static let headerHeight: CGFloat = 48
    static let fieldHeight: CGFloat = 44
    static let bottomPad: CGFloat = 14
    static let chipGap: CGFloat = 10
    static let resultInset: CGFloat = 8
    static let chipSize = CGSize(width: 72, height: 48)
    static var composerHeight: CGFloat { bottomPad + fieldHeight + chipGap + chipSize.height + 10 }

    static func chipRect(inPanelFrame frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + inset, y: frame.minY + bottomPad + fieldHeight + chipGap,
               width: chipSize.width, height: chipSize.height)
    }
}
