import AppKit
import QuartzCore

@MainActor
enum Contraction {
    static func run(crop: CGImage, from startRect: CGRect, to chipRect: CGRect,
                    screen: NSScreen, overlay: NSWindow, panel: NSPanel,
                    panelFinal: CGRect, panelStart: CGRect, completion: @escaping () -> Void) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let flight = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        flight.level = WindowLevels.flight
        flight.isOpaque = false
        flight.backgroundColor = .clear
        flight.ignoresMouseEvents = true
        flight.hasShadow = false
        flight.isReleasedWhenClosed = false
        let host = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        host.wantsLayer = true
        flight.contentView = host
        let imageLayer = CALayer()
        imageLayer.contents = crop
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        imageLayer.cornerRadius = 2
        imageLayer.borderColor = NSColor.white.cgColor
        imageLayer.borderWidth = 1.5
        imageLayer.frame = local(startRect, on: screen)
        host.layer?.addSublayer(imageLayer)
        flight.orderFrontRegardless()

        panel.level = WindowLevels.panelAboveOverlay
        panel.setFrame(reduceMotion ? panelFinal : panelStart, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        let duration: TimeInterval = reduceMotion ? 0.15 : 0.42
        let curve = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = curve
            if !reduceMotion { panel.animator().setFrame(panelFinal, display: true) }
            panel.animator().alphaValue = 1
            overlay.animator().alphaValue = 0
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(curve)
        CATransaction.setCompletionBlock {
            Task { @MainActor in
                flight.orderOut(nil)
                flight.close()
                panel.level = WindowLevels.panel
                completion()
            }
        }
        if reduceMotion {
            imageLayer.opacity = 0
        } else {
            imageLayer.frame = local(chipRect, on: screen)
            imageLayer.cornerRadius = 8
        }
        CATransaction.commit()
    }

    private static func local(_ rect: CGRect, on screen: NSScreen) -> CGRect {
        rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
    }
}
