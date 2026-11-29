import AppKit

@MainActor
final class SelectionOverlayView: NSView {
    let image: CGImage
    let mapper: CoordinateMapper
    private(set) var selection: CGRect? {
        didSet {
            let previous = oldValue ?? .zero
            let current = selection ?? .zero
            let dirty = previous.union(current).insetBy(dx: -18, dy: -48)
            updateSelectionLayers()
            setNeedsDisplay(dirty.isEmpty ? bounds : dirty.intersection(bounds))
        }
    }
    var ocrRegions: [RecognizedTextRegion] = [] { didSet { updateOCRLayer() } }
    var onSettled: ((CGRect) -> Void)?
    var onCommit: ((CGRect) -> Void)?
    var onAddContext: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?
    var mode: SelectionMode = .both { didSet { needsDisplay = true } }
    var onModeChanged: ((SelectionMode) -> Void)?

    private enum Drag { case none, create(CGPoint), move(CGPoint), resize(Handle) }
    private var drag: Drag = .none
    private var cursorPoint = CGPoint.zero
    private var copiedLabel: String?
    private let imageLayer = CALayer()
    private let dimLayer = CAShapeLayer()
    private let ocrLayer = CAShapeLayer()
    private let ocrBraceLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private var handleLayers: [CAShapeLayer] = []
    private let toolbar = NSView()
    private var hintGlassView: NSView?
    private var wordmarkView: NSView?

    init(frame: NSRect, image: CGImage, mapper: CoordinateMapper) {
        self.image = image
        self.mapper = mapper
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        configureLayers()
        configureWordmark()
        configureToolbar()
        configureHint()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setSelection(_ rect: CGRect?) { selection = rect }

    private func configureLayers() {
        guard let root = layer else { return }
        imageLayer.contents = image
        imageLayer.contentsGravity = .resize
        imageLayer.contentsScale = mapper.scaleX
        imageLayer.frame = bounds
        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = NSColor.black.withAlphaComponent(0.32).cgColor
        ocrLayer.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor
        ocrLayer.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.32).cgColor
        ocrLayer.lineWidth = 0.8
        ocrBraceLayer.fillColor = nil
        ocrBraceLayer.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
        ocrBraceLayer.lineWidth = 1.5
        ocrBraceLayer.lineCap = .round
        ocrBraceLayer.lineJoin = .round
        borderLayer.fillColor = nil
        borderLayer.strokeColor = NSColor.white.cgColor
        borderLayer.lineWidth = 1.5
        handleLayers = Handle.allCases.map { _ in
            let item = CAShapeLayer()
            item.fillColor = NSColor.white.cgColor
            item.strokeColor = NSColor.controlAccentColor.cgColor
            item.lineWidth = 1.5
            item.shadowOpacity = 0.25
            item.shadowRadius = 2
            return item
        }
        [imageLayer, dimLayer, ocrLayer, ocrBraceLayer, borderLayer].forEach(root.addSublayer)
        handleLayers.forEach(root.addSublayer)
        updateOCRLayer()
        updateSelectionLayers()
    }

    private func configureToolbar() {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        let search = NSButton(title: "Search  ↵", target: self, action: #selector(commitSelection))
        search.bezelStyle = .rounded
        search.isBordered = false
        search.toolTip = "Enter searches this selection. Control+Option+Enter adds it as context."
        let copy = NSButton(title: "Copy text  ⌘C", target: self, action: #selector(copySelectedText))
        copy.bezelStyle = .rounded
        copy.isBordered = false
        stack.addArrangedSubview(search)
        stack.addArrangedSubview(copy)
        stack.translatesAutoresizingMaskIntoConstraints = false
        toolbar.wantsLayer = true
        toolbar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: toolbar.topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: -3)
        ])
        let glass = Glass.view(content: toolbar, cornerRadius: 17)
        glass.frame = toolbar.frame
        addSubview(glass)
        toolbarFrameView = glass
        glass.isHidden = true
    }

    private func configureHint() {
        let label = NSTextField(labelWithString: "Regalia · Drag to select · ⌃⌥↵ add context")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.sizeToFit()
        let shell = NSView(frame: CGRect(x: 0, y: 0, width: label.frame.width + 28, height: 34))
        label.frame.origin = CGPoint(x: 14, y: 9)
        shell.addSubview(label)
        let glass = Glass.view(content: shell, cornerRadius: 17)
        // Keep the hint below the mode selector; the old 52 pt placement collided
        // with the selector's 24–56 pt frame on every display.
        glass.frame = CGRect(x: bounds.midX - shell.frame.width/2, y: 70,
                             width: shell.frame.width, height: shell.frame.height)
        addSubview(glass)
        hintGlassView = glass
    }

    private func configureWordmark() {
        let shell = NSView(frame: CGRect(x: 24, y: bounds.maxY - 58, width: 190, height: 36))
        shell.wantsLayer = true
        let name = NSTextField(labelWithString: "R E G A L I A")
        name.font = .systemFont(ofSize: 12, weight: .semibold)
        name.textColor = NSColor.white.withAlphaComponent(0.82)
        name.frame = CGRect(x: 0, y: 15, width: 190, height: 15)
        let byline = NSTextField(labelWithString: "BY RYAN AHMED")
        byline.font = .systemFont(ofSize: 8, weight: .medium)
        byline.textColor = NSColor.white.withAlphaComponent(0.56)
        byline.frame = CGRect(x: 1, y: 1, width: 150, height: 12)
        shell.addSubview(name)
        shell.addSubview(byline)
        shell.setAccessibilityElement(false)
        addSubview(shell, positioned: .below, relativeTo: nil)
        wordmarkView = shell
    }

    func placeModeControl(_ control: NSView) {
        addSubview(control)
        control.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            control.centerXAnchor.constraint(equalTo: centerXAnchor),
            control.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            control.widthAnchor.constraint(equalToConstant: 220),
            control.heightAnchor.constraint(equalToConstant: 32)
        ])
    }

    private var toolbarFrameView: NSView?

    override func layout() {
        super.layout()
        imageLayer.frame = bounds
        if let wordmarkView { wordmarkView.frame.origin = CGPoint(x: 24, y: bounds.maxY - 58) }
        if let hintGlassView { hintGlassView.frame.origin = CGPoint(x: bounds.midX - hintGlassView.frame.width/2, y: 70) }
        updateSelectionLayers()
    }

    @objc private func commitSelection() { if let selection { onCommit?(selection) } }
    @objc private func copySelectedText() { if let selection { copySelectionText(selection) } }

    private func updateSelectionLayers() {
        guard layer != nil else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let path = CGMutablePath(); path.addRect(bounds)
        if let selection { path.addRect(selection) }
        dimLayer.path = path
        borderLayer.path = selection.map { CGPath(rect: $0, transform: nil) }
        for (handle, item) in zip(Handle.allCases, handleLayers) {
            guard let selection else { item.path = nil; continue }
            let center = SelectionGeometry.handlePoint(handle, in: selection)
            let radius = SelectionGeometry.handleRadius
            item.path = CGPath(ellipseIn: CGRect(x: center.x-radius, y: center.y-radius,
                                                  width: radius*2, height: radius*2), transform: nil)
        }
        if let selection {
            toolbarFrameView?.frame = toolbarRect(for: selection)
            toolbarFrameView?.isHidden = false
        } else {
            toolbarFrameView?.isHidden = true
        }
        CATransaction.commit()
    }

    private func updateOCRLayer() {
        let path = CGMutablePath()
        let braces = CGMutablePath()
        for region in ocrRegions {
            let box = mapper.viewRect(fromVisionNormalized: region.normalizedBox).insetBy(dx: -2, dy: -2)
            path.addRoundedRect(in: box, cornerWidth: 3, cornerHeight: 3)
            let length = min(8, min(box.width, box.height) / 3)
            let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (box.minX, box.minY, 1, 1), (box.maxX, box.minY, -1, 1),
                (box.minX, box.maxY, 1, -1), (box.maxX, box.maxY, -1, -1)
            ]
            for (x, y, dx, dy) in corners {
                braces.move(to: CGPoint(x: x + dx * length, y: y))
                braces.addLine(to: CGPoint(x: x, y: y))
                braces.addLine(to: CGPoint(x: x, y: y + dy * length))
            }
        }
        ocrLayer.path = path
        ocrBraceLayer.path = braces
    }

    override func mouseMoved(with event: NSEvent) {
        cursorPoint = convert(event.locationInWindow, from: nil)
        let hit = selection.map { SelectionGeometry.hitTest(cursorPoint, rect: $0) } ?? .outside
        let overOCR = ocrRegions.contains {
            mapper.viewRect(fromVisionNormalized: $0.normalizedBox).insetBy(dx: -4, dy: -3).contains(cursorPoint)
        }
        if mode == .text, overOCR, case .outside = hit { NSCursor.iBeam.set() }
        else { SelectionGeometry.cursor(for: hit).set() }
    }

    // Selection mode owns the display while active. Consume trackpad scrolling
    // so it can never scroll the tucked research panel or another responder.
    override func scrollWheel(with event: NSEvent) {}

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hintGlassView?.isHidden = true
        if let selected = selection {
            switch SelectionGeometry.hitTest(point, rect: selected) {
            case .handle(let handle): drag = .resize(handle); return
            case .inside: drag = .move(point); return
            case .outside: break
            }
        }
        if mode == .text,
           let region = ocrRegions.first(where: {
               mapper.viewRect(fromVisionNormalized: $0.normalizedBox).insetBy(dx: -4, dy: -3).contains(point)
           }) {
            let rect = mapper.viewRect(fromVisionNormalized: region.normalizedBox)
                .insetBy(dx: -4, dy: -3).intersection(bounds)
            selection = rect
            drag = .none
            onSettled?(rect)
            return
        }
        selection = nil
        drag = .create(point)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = SelectionGeometry.clamp(convert(event.locationInWindow, from: nil), to: bounds)
        switch drag {
        case .create(let start): selection = SelectionGeometry.rect(from: start, to: point)
        case .move(let last):
            guard let current = selection else { return }
            selection = SelectionGeometry.move(current,
                by: CGSize(width: point.x - last.x, height: point.y - last.y), bounds: bounds)
            drag = .move(point)
        case .resize(let handle):
            guard let current = selection else { return }
            selection = SelectionGeometry.resize(current, handle: handle, to: point, bounds: bounds)
        case .none: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = .none }
        guard let selected = selection else { return }
        guard selected.width >= SelectionGeometry.minSize,
              selected.height >= SelectionGeometry.minSize else {
            let point = convert(event.locationInWindow, from: nil)
            if let region = ocrRegions.first(where: { mapper.viewRect(fromVisionNormalized: $0.normalizedBox).contains(point) }) {
                let snapped = mapper.viewRect(fromVisionNormalized: region.normalizedBox).insetBy(dx: -4, dy: -3)
                selection = snapped.intersection(bounds)
                if let selection { onSettled?(selection) }
            } else {
                selection = nil
            }
            return
        }
        onSettled?(selected)
    }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53: onCancel?()
        case 48:
            mode = mode.nextMode(forward: !event.modifierFlags.contains(.shift))
            onModeChanged?(mode)
            needsDisplay = true
        case 8 where event.modifierFlags.contains(.command):
            if let selection { copySelectionText(selection) }
        case 36, 76:
            if let selected = selection {
                let action = SelectionCommitAction.resolve(
                    control: event.modifierFlags.contains(.control),
                    option: event.modifierFlags.contains(.option))
                if action == .addContext {
                    onAddContext?(selected)
                } else {
                    onCommit?(selected)
                }
            }
        case 123, 124, 125, 126:
            guard let selected = selection else { return }
            let delta: CGSize
            switch event.keyCode {
            case 123: delta = CGSize(width: -step, height: 0)
            case 124: delta = CGSize(width: step, height: 0)
            case 125: delta = CGSize(width: 0, height: -step)
            default: delta = CGSize(width: 0, height: step)
            }
            let moved = SelectionGeometry.move(selected, by: delta, bounds: bounds)
            selection = moved
            onSettled?(moved)
        default: super.keyDown(with: event)
        }
    }

    private func copySelectionText(_ rect: CGRect) {
        let text = ocrRegions.text(in: rect, mapper: mapper)
        guard !text.isEmpty else { copiedLabel = "No text found"; needsDisplay = true; return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedLabel = "Copied"
        needsDisplay = true
    }

    private func toolbarRect(for rect: CGRect) -> CGRect {
        let y = rect.minY > 52 ? rect.minY - 42 : rect.maxY + 10
        return CGRect(x: max(bounds.minX + 8, min(rect.minX, bounds.maxX - 264)), y: y, width: 256, height: 32)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard NSGraphicsContext.current?.cgContext != nil else { return }
    }

    private func drawPill(_ title: String?, in rect: CGRect) {
        NSColor(white: 0.12, alpha: 0.90).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 16, yRadius: 16).fill()
        guard let title else { return }
        (title as NSString).draw(at: CGPoint(x: rect.minX + 16, y: rect.minY + 9), withAttributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white
        ])
    }
}

@MainActor
final class OverlayWindowController {
    private let window: OverlayWindow
    private let capturedFrame: CapturedFrame
    private let recognizer = TextRecognitionService()
    var onCancel: (() -> Void)?
    var onCommit: ((CapturedFrame, CGImage, CGRect) -> Void)?
    var onAddContext: ((CapturedFrame, CGImage, CGRect) -> Void)?
    var onSettled: ((CapturedFrame, CGImage, CGRect) -> Void)?
    var onRecognizedText: ((String, SelectionMode) -> Void)?
    var mode: SelectionMode = .both { didSet { syncModeControl() } }
    var onModeChanged: ((SelectionMode) -> Void)?
    var windowForFlight: NSWindow { window }

    init(frame: CapturedFrame, screen: NSScreen, selection: CGRect? = nil) {
        capturedFrame = frame
        window = OverlayWindow(screen: screen)
        let localFrame = CGRect(origin: .zero, size: screen.frame.size)
        let mapper = CoordinateMapper(displayFrame: CGRect(origin: .zero, size: screen.frame.size),
                                      pixelSize: CGSize(width: frame.image.width, height: frame.image.height))
        let view = SelectionOverlayView(frame: localFrame, image: frame.image, mapper: mapper)
        view.setSelection(selection)
        view.mode = mode
        view.onModeChanged = { [weak self] mode in
            self?.mode = mode
            self?.onModeChanged?(mode)
        }
        view.onCancel = { [weak self] in self?.onCancel?() }
        view.onSettled = { [weak self] rect in
            guard let self, let crop = self.mapper.crop(self.capturedFrame.image, viewRect: rect) else { return }
            self.onSettled?(self.capturedFrame, crop, rect)
        }
        view.onCommit = { [weak self] rect in
            guard let self, let crop = self.mapper.crop(self.capturedFrame.image, viewRect: rect) else { return }
            #if DEBUG
            NSLog("Regalia crop ready: %d × %d px", crop.width, crop.height)
            #endif
            let capturedFrame = self.capturedFrame
            let recognizer = self.recognizer
            let onRecognizedText = self.onRecognizedText
            Signposts.mark("cropReady")
            self.onCommit?(capturedFrame, crop, rect)
            Task {
                let regions = (try? await recognizer.recognize(crop, accurate: true)) ?? []
                let cropMapper = CoordinateMapper(displayFrame: CGRect(x: 0, y: 0, width: rect.width, height: rect.height),
                                                  pixelSize: CGSize(width: crop.width, height: crop.height))
                let text = regions.text(in: CGRect(origin: .zero, size: rect.size), mapper: cropMapper)
                onRecognizedText?(text, SelectionInterpreter.mode(text: text, regions: regions,
                                                                  selection: CGRect(origin: .zero, size: rect.size), mapper: cropMapper))
            }
        }
        view.onAddContext = { [weak self] rect in
            guard let self, let crop = self.mapper.crop(self.capturedFrame.image, viewRect: rect) else { return }
            self.onAddContext?(self.capturedFrame, crop, rect)
        }
        let modeControl = NSSegmentedControl(labels: ["Text", "Visual", "Both"], trackingMode: .selectOne,
                                              target: nil, action: nil)
        modeControl.selectedSegment = mode == .text ? 0 : (mode == .visual ? 1 : 2)
        modeControl.translatesAutoresizingMaskIntoConstraints = false
        modeControl.target = self
        modeControl.action = #selector(modeControlChanged(_:))
        self.modeControl = modeControl
        view.placeModeControl(modeControl)
        self.selectionView = view
        window.contentView = view
    }

    private weak var selectionView: SelectionOverlayView?
    private weak var modeControl: NSSegmentedControl?

    @objc private func modeControlChanged(_ sender: NSSegmentedControl) {
        let mode: SelectionMode = sender.selectedSegment == 0 ? .text : (sender.selectedSegment == 1 ? .visual : .both)
        self.mode = mode
        onModeChanged?(mode)
    }

    func cycleMode(forward: Bool = true) {
        mode = mode.nextMode(forward: forward)
        onModeChanged?(mode)
    }

    private func syncModeControl() {
        selectionView?.mode = mode
        modeControl?.selectedSegment = mode == .text ? 0 : (mode == .visual ? 1 : 2)
    }

    private var mapper: CoordinateMapper {
        CoordinateMapper(displayFrame: CGRect(origin: .zero, size: capturedFrame.displayFrame.size),
                         pixelSize: CGSize(width: capturedFrame.image.width, height: capturedFrame.image.height))
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.level = WindowLevels.overlay
        window.ignoresMouseEvents = false
        window.acceptsMouseMovedEvents = true
        window.makeKeyAndOrderFront(nil)
        if let view = window.contentView { window.makeFirstResponder(view) }
        if let view = selectionView {
            Task { [weak view] in
                let regions = (try? await recognizer.recognize(capturedFrame.image, accurate: false)) ?? []
                view?.ocrRegions = regions
            }
        }
    }

    func close() { window.close() }
}
