import CoreGraphics

/// Maps the overlay's local AppKit point space to the captured display's pixel space.
struct CoordinateMapper {
    let displayFrame: CGRect
    let pixelSize: CGSize

    var scaleX: CGFloat { pixelSize.width / displayFrame.width }
    var scaleY: CGFloat { pixelSize.height / displayFrame.height }

    func pixelRect(fromViewRect rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * scaleX,
               y: (displayFrame.height - rect.maxY) * scaleY,
               width: rect.width * scaleX,
               height: rect.height * scaleY).integral
    }

    func viewRect(fromPixelRect rect: CGRect) -> CGRect {
        CGRect(x: rect.minX / scaleX,
               y: displayFrame.height - rect.maxY / scaleY,
               width: rect.width / scaleX,
               height: rect.height / scaleY)
    }

    func viewRect(fromVisionNormalized rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * displayFrame.width,
               y: rect.minY * displayFrame.height,
               width: rect.width * displayFrame.width,
               height: rect.height * displayFrame.height)
    }

    func screenRect(fromViewRect rect: CGRect) -> CGRect {
        rect.offsetBy(dx: displayFrame.minX, dy: displayFrame.minY)
    }

    func crop(_ image: CGImage, viewRect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let pixels = pixelRect(fromViewRect: viewRect).intersection(bounds)
        guard !pixels.isNull, !pixels.isEmpty else { return nil }
        return image.cropping(to: pixels)
    }
}
