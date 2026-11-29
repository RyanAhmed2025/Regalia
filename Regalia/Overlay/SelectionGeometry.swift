import AppKit

enum Handle: CaseIterable { case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left }
enum SelectionHit { case handle(Handle), inside, outside }

enum SelectionGeometry {
    static let minSize: CGFloat = 24
    static let handleRadius: CGFloat = 5
    static let hitSlop: CGFloat = 9

    static func handlePoint(_ handle: Handle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .top: CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.maxY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .bottom: CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    static func hitTest(_ point: CGPoint, rect: CGRect) -> SelectionHit {
        for handle in Handle.allCases {
            let center = handlePoint(handle, in: rect)
            if hypot(point.x - center.x, point.y - center.y) <= handleRadius + hitSlop {
                return .handle(handle)
            }
        }
        return rect.contains(point) ? .inside : .outside
    }

    static func rect(from first: CGPoint, to second: CGPoint) -> CGRect {
        CGRect(x: min(first.x, second.x), y: min(first.y, second.y),
               width: abs(first.x - second.x), height: abs(first.y - second.y))
    }

    static func clamp(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX),
                 y: min(max(point.y, bounds.minY), bounds.maxY))
    }

    static func resize(_ rect: CGRect, handle: Handle, to point: CGPoint, bounds: CGRect) -> CGRect {
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        let point = clamp(point, to: bounds)
        switch handle {
        case .left, .topLeft, .bottomLeft: minX = min(point.x, maxX - minSize)
        case .right, .topRight, .bottomRight: maxX = max(point.x, minX + minSize)
        default: break
        }
        switch handle {
        case .bottom, .bottomLeft, .bottomRight: minY = min(point.y, maxY - minSize)
        case .top, .topLeft, .topRight: maxY = max(point.y, minY + minSize)
        default: break
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func move(_ rect: CGRect, by delta: CGSize, bounds: CGRect) -> CGRect {
        var moved = rect.offsetBy(dx: delta.width, dy: delta.height)
        moved.origin.x = min(max(moved.origin.x, bounds.minX), bounds.maxX - moved.width)
        moved.origin.y = min(max(moved.origin.y, bounds.minY), bounds.maxY - moved.height)
        return moved
    }

    static func cursor(for hit: SelectionHit) -> NSCursor {
        switch hit {
        case .inside: .openHand
        case .outside: .crosshair
        case .handle(let handle):
            switch handle {
            case .left, .right: .resizeLeftRight
            case .top, .bottom: .resizeUpDown
            default: .crosshair
            }
        }
    }
}
