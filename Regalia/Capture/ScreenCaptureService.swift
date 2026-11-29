import ScreenCaptureKit
import AppKit
import CoreGraphics

struct CapturedFrame {
    let image: CGImage
    let displayFrame: CGRect
    let scale: CGFloat
    let displayID: CGDirectDisplayID
    let capturedAt: Date
}

enum CaptureError: Error { case permissionDenied, displayNotFound }

enum DisplayProvider {
    static func targetScreen() -> NSScreen {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
    }
}

final class ScreenCaptureService {
    func capture(screen: NSScreen, excludingWindowIDs: [CGWindowID] = []) async throws -> CapturedFrame {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permissionDenied }
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            throw CaptureError.displayNotFound
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.displayNotFound }
        let excluded = content.windows.filter { excludingWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return CapturedFrame(image: image, displayFrame: screen.frame, scale: scale, displayID: id, capturedAt: Date())
    }
}
