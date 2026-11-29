import AppKit
import SwiftUI
import QuartzCore
import WebKit

enum ResearchMode: String {
    case search, chat
}

@MainActor
final class PanelWindow: NSPanel {
    private(set) var isInteracting = false
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, !ignoresMouseEvents {
            let target = contentView?.hitTest(event.locationInWindow)
            if !isWithin(target, identifier: "regalia.composer"),
               !isWithin(target, identifier: "regalia.contexts"),
               !isWithin(target, identifier: "regalia.results"),
               let results = descendant(in: contentView, matching: "regalia.results") {
                results.scrollWheel(with: event)
                return
            }
        }
        if event.type == .leftMouseDown || event.type == .rightMouseDown { isInteracting = true }
        super.sendEvent(event)
        if event.type == .leftMouseUp || event.type == .rightMouseUp { isInteracting = false }
    }

    private func isWithin(_ view: NSView?, identifier: String) -> Bool {
        var current = view
        while let node = current {
            if node.accessibilityIdentifier() == identifier { return true }
            current = node.superview
        }
        return false
    }

    private func descendant(in view: NSView?, matching identifier: String) -> NSView? {
        guard let view else { return nil }
        if view.accessibilityIdentifier() == identifier { return view }
        for child in view.subviews {
            if let match = descendant(in: child, matching: identifier) { return match }
        }
        return nil
    }
}

@MainActor
final class PanelNoticeState: ObservableObject {
    @Published var text: String?
    @Published var canUndo = false
    var undo: (() -> Void)?
    private var generation: UInt64 = 0

    func showUndo(_ text: String, action: @escaping () -> Void) {
        generation &+= 1
        let token = generation
        self.text = text
        canUndo = true
        undo = action
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, token == self.generation else { return }
            self.text = nil; self.canUndo = false; self.undo = nil
        }
    }

    func showMessage(_ text: String, duration: TimeInterval = 3) {
        generation &+= 1
        let token = generation
        self.text = text; canUndo = false; undo = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, token == self.generation else { return }
            self.text = nil
        }
    }

    func dismiss() { generation &+= 1; text = nil; canUndo = false; undo = nil }
}

@MainActor
final class PanelWindowController {
    private let panel = PanelWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
    private var hostingView: NSHostingView<PanelContentView>?
    private var onRefine: (() -> Void)?
    private var onRefineItem: ((UUID) -> Void)?
    private var onAddContext: (() -> Void)?
    private var onActivateCard: ((UUID) -> Void)?
    private var onRemoveContext: ((UUID) -> Void)?
    private var onDraftChange: ((String) -> Void)?
    private var onRouteChange: ((Route) -> Void)?
    private var onCloseBranch: (() -> Void)?
    private var onHide: (() -> Void)?
    private var onClose: (() -> Void)?
    private var onRemoveCrop: (() -> Void)?
    private var onSend: ((String, ResearchMode) -> Void)?
    private var onUseGemini: (() -> Void)?
    private var onComposerClick: (() -> Void)?
    private(set) var composerWasManuallyClicked = false
    private let webHost = WebHost()
    private let noticeState = PanelNoticeState()
    private var googleSessions: [UUID: GoogleSession] = [:]
    private struct ParkedWebSession {
        let interaction: Data?
        let url: URL?
        let phase: SearchPhase
        let query: String?
    }
    private var parkedSessions: [UUID: ParkedWebSession] = [:]
    private var sessionLRU: [UUID] = []
    private var activeSessionID: UUID?
    private var geminiTasks: [UUID: Task<Void, Never>] = [:]
    private static let maxLiveWebSessions = 4
    private static let busyOverflowWebSessions = 6
    private var expanded = false
    var isExpanded: Bool { expanded }
    private var outsideMonitor: Any?
    private var peekPanel: NSPanel?
    private var peekTarget: PeekTabTarget?
    private weak var peekHost: NSView?
    private weak var peekButton: PeekHoverButton?
    private var cardSwitcherPanel: NSPanel?
    private var expandedFrame = CGRect.zero
    private var panelScreen: NSScreen?
    private var visibilityGeneration: UInt64 = 0
    private var lastExpandedAt = Date.distantPast

    private func googleSession(for cardID: UUID) -> GoogleSession {
        activeSessionID = cardID
        sessionLRU.removeAll { $0 == cardID }; sessionLRU.append(cardID)
        if let session = googleSessions[cardID] { enforceSessionBudget(); return session }
        let session = GoogleSession()
        if let parked = parkedSessions.removeValue(forKey: cardID) {
            session.restoreParked(interaction: parked.interaction, url: parked.url,
                                  phase: parked.phase, query: parked.query)
        }
        googleSessions[cardID] = session
        enforceSessionBudget()
        return session
    }

    func removeSession(for cardID: UUID) {
        googleSessions.removeValue(forKey: cardID)?.reset()
        geminiTasks.removeValue(forKey: cardID)?.cancel()
        parkedSessions[cardID] = nil
        sessionLRU.removeAll { $0 == cardID }
    }

    func pauseActiveSearch() -> UUID? {
        guard let cardID = activeSessionID else { return nil }
        if let task = geminiTasks.removeValue(forKey: cardID) { task.cancel() }
        googleSessions[cardID]?.pauseForSelection()
        return cardID
    }

    private func enforceSessionBudget() {
        let busyExists = googleSessions.values.contains { session in
            switch session.phase {
                  case .searching, .preparingImage, .uploading, .refining, .needsUser(_): return true
            default: return false
            }
        }
        let limit = busyExists ? Self.busyOverflowWebSessions : Self.maxLiveWebSessions
        while googleSessions.count > limit,
              let victim = sessionLRU.first(where: { id in
                  guard id != activeSessionID, let session = googleSessions[id] else { return false }
                  switch session.phase {
                  case .searching, .preparingImage, .uploading, .refining, .needsUser(_): return false
                  default: return true
                  }
              }), let session = googleSessions.removeValue(forKey: victim) {
            parkedSessions[victim] = ParkedWebSession(
                interaction: session.webView.interactionState as? Data,
                url: session.webView.url, phase: session.phase, query: session.currentQuery)
            session.webView.stopLoading()
            session.reset()
            sessionLRU.removeAll { $0 == victim }
        }
    }

    init() {
        panel.level = WindowLevels.panel
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.becomesKeyOnlyIfNeeded = false
    }

    func show(card: ResearchCard, cards: [ResearchCard], cardCount: Int, screen: NSScreen, crop: CGImage?,
              onRefine: @escaping () -> Void,
              onRefineItem: @escaping (UUID) -> Void,
              onAddContext: @escaping () -> Void,
              onActivateCard: @escaping (UUID) -> Void,
              onRemoveContext: @escaping (UUID) -> Void,
              onDraftChange: @escaping (String) -> Void,
              onRouteChange: @escaping (Route) -> Void,
              onHide: @escaping () -> Void,
              onCloseBranch: @escaping () -> Void,
              onClose: @escaping () -> Void,
              onRemoveCrop: @escaping () -> Void,
              onSend: @escaping (String, ResearchMode) -> Void, onUseGemini: @escaping () -> Void,
              sourceRect: CGRect? = nil, overlayWindow: NSWindow? = nil,
              completion: @escaping () -> Void = {}) {
        self.onRefine = onRefine
        self.onRefineItem = onRefineItem
        self.onAddContext = onAddContext
        self.onActivateCard = onActivateCard
        self.onRemoveContext = onRemoveContext
        self.onDraftChange = onDraftChange
        self.onRouteChange = onRouteChange
        self.onCloseBranch = onCloseBranch
        self.onHide = onHide
        self.onClose = onClose
        // Context removal changes what the next query sends, while preserving the
        // current result card and its scroll position.
        self.onRemoveCrop = onRemoveCrop
        self.onSend = onSend
        self.onUseGemini = onUseGemini
        composerWasManuallyClicked = false
        onComposerClick = { [weak self] in self?.composerWasManuallyClicked = true }
        let style = PanelStyle(rawValue: UserDefaults.standard.string(forKey: "panelStyle") ?? "rightDrawer") ?? .rightDrawer
        let finalFrame = style.finalFrame(in: screen.visibleFrame)
        expandedFrame = finalFrame
        panelScreen = screen
        let wasAlreadyExpanded = expanded && panel.isVisible
        expanded = true
        panel.ignoresMouseEvents = false
        panel.level = WindowLevels.panel
        lastExpandedAt = Date()
        peekPanel?.orderOut(nil)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let panelStart = style.offscreenFrame(from: finalFrame, in: screen.visibleFrame)
        if !wasAlreadyExpanded { panel.setFrame(reduceMotion ? finalFrame : panelStart, display: false) }

        let content = PanelContentView(card: card, cards: cards, cardCount: cardCount, crop: crop,
                                       webHost: webHost, googleSession: googleSession(for: card.id),
                                       noticeState: noticeState,
                                       onRefine: onRefine,
                                       onRefineItem: onRefineItem,
                                       onAddContext: onAddContext,
                                       onActivateCard: onActivateCard,
                                       onShowCardSwitcher: { self.showCardSwitcher(cards: cards, activeID: card.id, onSelect: onActivateCard) },
                                       onRemoveContext: onRemoveContext,
                                       onDraftChange: onDraftChange,
                                       onRouteChange: onRouteChange,
                                       onCloseBranch: onCloseBranch,
                                       onHide: onHide,
                                       onRemoveCrop: self.onRemoveCrop ?? {},
                                       onClose: onClose,
                                       onOpenBrowser: { if let url = self.googleSession(for: card.id).webView.url { NSWorkspace.shared.open(url) } },
                                       onSend: onSend, onUseGemini: onUseGemini,
                                       onComposerClick: onComposerClick ?? {})
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(origin: .zero, size: finalFrame.size)
        hostingView = host
        panel.contentView = Glass.view(content: host, cornerRadius: Brand.Radius.panel)
        if wasAlreadyExpanded {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            panel.makeKey()
            completion()
        } else if let sourceRect, let overlayWindow, let crop {
            Contraction.run(crop: crop, from: sourceRect, to: PanelLayout.chipRect(inPanelFrame: finalFrame),
                            screen: screen, overlay: overlayWindow, panel: panel, panelFinal: finalFrame,
                            panelStart: panelStart, completion: completion)
        } else {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduceMotion ? 0.15 : 0.42
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
                if !reduceMotion { panel.animator().setFrame(finalFrame, display: true) }
                panel.animator().alphaValue = 1
            } completionHandler: {
                completion()
            }
        }
        updateDismissBehavior()
    }

    func update(card: ResearchCard, cards: [ResearchCard], cardCount: Int, crop: CGImage?) {
        hostingView?.rootView = PanelContentView(card: card, cards: cards, cardCount: cardCount, crop: crop,
                                                 webHost: webHost, googleSession: googleSession(for: card.id),
                                                 noticeState: noticeState,
                                                 onRefine: onRefine ?? {},
                                                 onRefineItem: onRefineItem ?? { _ in },
                                                 onAddContext: onAddContext ?? {},
                                                 onActivateCard: onActivateCard ?? { _ in },
                                                 onShowCardSwitcher: { self.showCardSwitcher(cards: cards, activeID: card.id, onSelect: self.onActivateCard ?? { _ in }) },
                                                 onRemoveContext: onRemoveContext ?? { _ in },
                                                 onDraftChange: onDraftChange ?? { _ in },
                                                 onRouteChange: onRouteChange ?? { _ in },
                                                 onCloseBranch: onCloseBranch ?? {},
                                                 onHide: onHide ?? {},
                                                 onRemoveCrop: onRemoveCrop ?? {},
                                                 onClose: onClose ?? {},
                                                 onOpenBrowser: { if let url = self.googleSession(for: card.id).webView.url { NSWorkspace.shared.open(url) } },
                                                 onSend: onSend ?? { _, _ in },
                                                 onUseGemini: onUseGemini ?? {},
                                                 onComposerClick: onComposerClick ?? {})
    }

    func showUndoNotice(_ message: String, undo: @escaping () -> Void) {
        noticeState.showUndo(message, action: undo)
    }

    func showNotice(_ message: String) { noticeState.showMessage(message) }

    func showCardSwitcher(cards: [ResearchCard], activeID: UUID?,
                          onSelect: @escaping (UUID) -> Void) {
        guard let screen = panelScreen, cards.count > 1 else { return }
        let selector: NSPanel
        if let existing = cardSwitcherPanel {
            selector = existing
        } else {
            selector = NSPanel(contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            selector.level = WindowLevels.panelAboveOverlay
            selector.isOpaque = false
            selector.backgroundColor = .clear
            selector.hasShadow = false
            selector.hidesOnDeactivate = false
            selector.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let blur = NSVisualEffectView(frame: screen.frame)
            blur.autoresizingMask = [.width, .height]
            blur.material = .fullScreenUI
            blur.blendingMode = .behindWindow
            blur.state = .active
            let host = NSHostingView(rootView: CardSwitcherView(cards: cards, activeID: activeID,
                onSelect: { [weak self] id in onSelect(id); self?.cardSwitcherPanel?.orderOut(nil) },
                onDismiss: { [weak self] in self?.cardSwitcherPanel?.orderOut(nil) }))
            host.frame = blur.bounds
            host.autoresizingMask = [.width, .height]
            blur.addSubview(host)
            selector.contentView = blur
            cardSwitcherPanel = selector
        }
        if let blur = selector.contentView as? NSVisualEffectView,
           let host = blur.subviews.first as? NSHostingView<CardSwitcherView> {
            host.rootView = CardSwitcherView(cards: cards, activeID: activeID,
                onSelect: { [weak self] id in onSelect(id); self?.cardSwitcherPanel?.orderOut(nil) },
                onDismiss: { [weak self] in self?.cardSwitcherPanel?.orderOut(nil) })
        }
        selector.setFrame(screen.frame, display: true)
        selector.orderFrontRegardless()
    }

    func searchGoogle(_ input: SearchInput) {
        let googleSession = googleSession(for: input.sessionID)
        webHost.prepareForGoogle()
        let route = SearchRoute.resolve(isVisualSelection: input.selectionMode != .text,
                                        cropAttached: input.crop != nil,
                                        ocrText: input.ocrText,
                                        prompt: input.prompt)
        switch route {
        case .text(let query): googleSession.search(text: query)
        case .visual(let query):
            guard let crop = input.crop else {
                googleSession.showError("The selected image could not be encoded.")
                return
            }
            googleSession.search(image: crop, query: query)
        case .invalid(let message): googleSession.showError(message)
        }
    }

    func requestGeminiConsent(completion: @escaping (Bool) -> Void) {
        if UserDefaults.standard.bool(forKey: "consent_gemini") { completion(true); return }
        let alert = NSAlert()
        alert.messageText = "Send this selection to Gemini?"
        alert.informativeText = "Gemini receives the selected crop, recognized text, and your question. Regalia sends it using the API key stored in Keychain."
        alert.addButton(withTitle: "Send")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't ask again")
        alert.beginSheetModal(for: panel) { response in
            if response == .alertThirdButtonReturn {
                UserDefaults.standard.set(true, forKey: "consent_gemini")
                completion(true)
            } else {
                completion(response == .alertFirstButtonReturn)
            }
        }
    }

    func searchGemini(_ input: SearchInput, history: [ChatMessage], onText: @escaping (String) -> Void,
                      onFailure: @escaping (String) -> Void, onComplete: @escaping () -> Void) {
        googleSession(for: input.sessionID).reset()
        webHost.beginGemini()
        geminiTasks[input.sessionID]?.cancel()
        let sessionID = input.sessionID
        geminiTasks[sessionID] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.geminiTasks[sessionID] = nil }
            let model = UserDefaults.standard.string(forKey: "geminiModel") ?? "gemini-2.5-flash"
            let provider = GeminiProvider(model: model,
                                          grounding: UserDefaults.standard.object(forKey: "geminiGrounding") as? Bool ?? true,
                                          history: history)
            for await event in provider.submit(input) {
                switch event {
                case .text(let text): onText(text)
                case .failed(let message): onFailure(message)
                case .finished: onComplete()
                case .needsUserAction, .navigate, .stageUpload: break
                }
            }
        }
    }

    func updateDismissBehavior() {
        let enabled = UserDefaults.standard.bool(forKey: "hideToEdge") && expanded && panel.isVisible
        if enabled, outsideMonitor == nil {
            outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                let point = NSEvent.mouseLocation
                Task { @MainActor in self?.hideToEdgeIfOutside(at: point) }
            }
        } else if !enabled, let outsideMonitor {
            NSEvent.removeMonitor(outsideMonitor); self.outsideMonitor = nil
        }
    }

    func updatePanelStyle() {
        guard let panelScreen else { return }
        let style = PanelStyle(rawValue: UserDefaults.standard.string(forKey: "panelStyle") ?? "rightDrawer") ?? .rightDrawer
        let final = style.finalFrame(in: panelScreen.visibleFrame)
        expandedFrame = final
        if expanded {
            panel.setFrame(final, display: true)
            lastExpandedAt = Date()
            updateDismissBehavior()
        } else {
            let parked = style.offscreenFrame(from: final, in: panelScreen.visibleFrame)
            panel.setFrame(parked, display: false)
            showPeekTab(on: panelScreen)
        }
    }

    private func hideToEdgeIfOutside(at point: CGPoint) {
        guard UserDefaults.standard.bool(forKey: "hideToEdge"), expanded, panel.isVisible,
              Date().timeIntervalSince(lastExpandedAt) >= 0.25,
              !panel.frame.insetBy(dx: -6, dy: -6).contains(point), !panel.isInteracting,
              NSApp.modalWindow == nil,
              !NSApp.windows.contains(where: { $0.isSheet && $0.isVisible }),
              panelScreen != nil else { return }
        hidePanelToEdge()
    }

    private func showPeekTab(on screen: NSScreen) {
        let style = PanelStyle(rawValue: UserDefaults.standard.string(forKey: "panelStyle") ?? "rightDrawer") ?? .rightDrawer
        let edge: PeekEdge
        switch style {
        case .rightDrawer: edge = .right
        case .leftDrawer: edge = .left
        case .topDropdown: edge = .top
        case .bottomLiftUp: edge = .bottom
        case .floatingCard:
            let distances: [(PeekEdge, CGFloat)] = [
                (.left, expandedFrame.midX - screen.visibleFrame.minX),
                (.right, screen.visibleFrame.maxX - expandedFrame.midX),
                (.top, screen.visibleFrame.maxY - expandedFrame.midY),
                (.bottom, expandedFrame.midY - screen.visibleFrame.minY)
            ]
            edge = distances.min(by: { $0.1 < $1.1 })?.0 ?? .right
        }
        let vertical = edge == .left || edge == .right
        let size = CGSize(width: vertical ? 42 : 108, height: vertical ? 108 : 42)
        let frame: CGRect
        switch edge {
        case .left: frame = CGRect(x: screen.visibleFrame.minX, y: screen.visibleFrame.midY - size.height / 2, width: size.width, height: size.height)
        case .right: frame = CGRect(x: screen.visibleFrame.maxX - size.width, y: screen.visibleFrame.midY - size.height / 2, width: size.width, height: size.height)
        case .top: frame = CGRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height, width: size.width, height: size.height)
        case .bottom: frame = CGRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY, width: size.width, height: size.height)
        }
        if peekPanel == nil {
            let target = PeekTabTarget()
            target.expand = { [weak self] in self?.expandFromPeek() }
            peekTarget = target
            let tab = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            tab.level = WindowLevels.panel
            tab.isOpaque = false; tab.backgroundColor = .clear; tab.hasShadow = true
            tab.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let button = PeekHoverButton(title: "", target: target, action: #selector(PeekTabTarget.activate))
            button.isBordered = false; button.imagePosition = .imageOnly
            button.contentTintColor = .secondaryLabelColor
            let host = NSView(frame: CGRect(origin: .zero, size: size))
            button.frame = host.bounds; button.autoresizingMask = [.width, .height]; host.addSubview(button)
            tab.contentView = Glass.view(content: host, cornerRadius: 20)
            peekHost = host; peekButton = button
            peekPanel = tab
        }
        peekHost?.frame = CGRect(origin: .zero, size: size)
        peekButton?.frame = CGRect(origin: .zero, size: size)
        let arrow: String
        switch edge { case .left: arrow = "chevron.right"; case .right: arrow = "chevron.left"; case .top: arrow = "chevron.down"; case .bottom: arrow = "chevron.up" }
        peekButton?.image = NSImage(systemSymbolName: arrow, accessibilityDescription: "Expand Regalia")
        peekButton?.setAccessibilityLabel("Regalia, click to expand research")
        peekPanel?.setFrame(frame, display: true)
        peekButton?.onHover = { [weak peekButton] isInside in
            // Keep the hit target stationary; moving its window under the pointer
            // made enter and exit tracking fire repeatedly, causing visible flutter.
            peekButton?.contentTintColor = isInside ? Brand.violetNS : .secondaryLabelColor
        }
        peekPanel?.orderFrontRegardless()
    }

    private func expandFromPeek() {
        guard !expandedFrame.isEmpty else { return }
        visibilityGeneration &+= 1
        let generation = visibilityGeneration
        expanded = true
        lastExpandedAt = Date()
        panel.ignoresMouseEvents = false
        peekPanel?.orderOut(nil)
        panel.orderFrontRegardless()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let start = reduceMotion ? expandedFrame : expandedFrame.offsetBy(dx: 12, dy: 0)
        panel.setFrame(start, display: false)
        panel.alphaValue = reduceMotion ? 1 : 0.82
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? Motion.standard : Motion.panel
            context.timingFunction = Motion.curve
            panel.animator().setFrame(expandedFrame, display: true)
            if !reduceMotion { panel.animator().alphaValue = 1 }
        } completionHandler: { [weak self] in
            guard let self, generation == self.visibilityGeneration else { return }
            self.panel.setFrame(self.expandedFrame, display: true)
            self.panel.alphaValue = 1
            self.updateDismissBehavior()
        }
        updateDismissBehavior()
    }

    func close() {
        visibilityGeneration &+= 1
        expanded = false
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor); self.outsideMonitor = nil }
        peekPanel?.orderOut(nil)
        cardSwitcherPanel?.orderOut(nil)
        webHost.discardStagedUpload()
        googleSessions.values.forEach { $0.reset() }
        googleSessions.removeAll()
        panel.orderOut(nil)
        hostingView = nil
    }

    func hideForSelection(completion: @escaping () -> Void = {}) {
        guard expanded else { peekPanel?.orderOut(nil); completion(); return }
        hidePanelToEdge(showPeek: false, completion: completion)
    }
    func hidePanelToEdge(completion: @escaping () -> Void = {}) {
        hidePanelToEdge(showPeek: true, completion: completion)
    }

    func suspendPeekForSelection() {
        peekPanel?.orderOut(nil)
        panel.ignoresMouseEvents = true
        panel.level = WindowLevels.panel
    }

    func restorePeekAfterSelection() {
        guard !expanded, let panelScreen else { return }
        showPeekTab(on: panelScreen)
    }

    private func hidePanelToEdge(showPeek: Bool, completion: @escaping () -> Void) {
        guard expanded, let panelScreen else { completion(); return }
        visibilityGeneration &+= 1
        let generation = visibilityGeneration
        expanded = false
        panel.ignoresMouseEvents = true
        updateDismissBehavior()
        if showPeek { showPeekTab(on: panelScreen) }
        else { peekPanel?.orderOut(nil) }
        let style = PanelStyle(rawValue: UserDefaults.standard.string(forKey: "panelStyle") ?? "rightDrawer") ?? .rightDrawer
        let parked = style.offscreenFrame(from: expandedFrame, in: panelScreen.visibleFrame)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var completionDelivered = false
        let finish: () -> Void = { [weak self] in
            guard let self, generation == self.visibilityGeneration, !completionDelivered else { return }
            completionDelivered = true
            self.panel.alphaValue = 1
            self.panel.setFrame(parked, display: false)
            self.panel.orderOut(nil)
            completion()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? Motion.standard : Motion.contraction
            context.timingFunction = Motion.curve
            panel.animator().setFrame(reduceMotion ? expandedFrame : parked, display: true)
            if reduceMotion { panel.animator().alphaValue = 0 }
        } completionHandler: { finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.contraction + 0.25) { [weak self] in
            guard let self, generation == self.visibilityGeneration, !self.expanded else { return }
            finish()
        }
    }

}

private final class PeekTabTarget: NSObject {
    var expand: (() -> Void)?
    @objc func activate() { expand?() }
}

private final class PeekHoverButton: NSButton {
    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(next); area = next
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

private enum PeekEdge: Equatable { case left, right, top, bottom }

private struct CardSwitcherView: View {
    let cards: [ResearchCard]
    let activeID: UUID?
    let onSelect: (UUID) -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: onDismiss)
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Research cards").font(.system(size: 28, weight: .semibold, design: .rounded))
                        Text("Choose a card to continue its search or chat.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(action: onDismiss) { Image(systemName: "xmark") }
                        .buttonStyle(.bordered).controlSize(.large).help("Close card selector")
                }
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 14) {
                        ForEach(cards.sorted(by: { $0.sequence < $1.sequence })) { card in
                            Button { onSelect(card.id) } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    Group {
                                        if let crop = card.crop {
                                            Image(decorative: crop, scale: 1).resizable().scaledToFill()
                                        } else {
                                            RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.06))
                                                .overlay(Image(systemName: card.route == .chat ? "sparkles" : "text.magnifyingglass")
                                                    .font(.system(size: 34)).foregroundStyle(.secondary))
                                        }
                                    }
                                    .frame(width: 248, height: 164).clipped()
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text("Research \(card.sequence)").font(.headline)
                                            Spacer()
                                            if card.isBusy { ProgressView().controlSize(.small) }
                                            else if case .failed = card.state { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                                            else { Circle().fill(card.state == .done ? Color.accentColor : Color.secondary.opacity(0.4)).frame(width: 7, height: 7) }
                                        }
                                        Text(card.title).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                                        Text(card.route == .chat ? "Chat" : "Google Search")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(12)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(card.id == activeID ? Color.accentColor : Color.primary.opacity(0.1),
                                            lineWidth: card.id == activeID ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 1100, maxHeight: 410)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.2), radius: 32, y: 14)
            .onTapGesture { }
        }
    }
}

private struct ChatMessageRow: View {
    let message: ChatMessage
    private var content: AttributedString {
        if message.text.isEmpty && message.role == .model { return AttributedString("Thinking…") }
        return (try? AttributedString(markdown: message.text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(message.text)
    }
    var body: some View {
        HStack {
            if message.role == .model { Spacer(minLength: 28) }
            Text(content).textSelection(.enabled).padding(12)
                .background(message.role == .user ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            if message.role == .user { Spacer(minLength: 28) }
        }
    }
}

private struct ChatTranscriptView: View {
    let messages: [ChatMessage]
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(messages) { message in ChatMessageRow(message: message).id(message.id) }
                }.padding(.vertical, 12)
            }
            .onChange(of: messages.count) { _, _ in
                guard let last = messages.last else { return }
                proxy.scrollTo(last.id, anchor: UnitPoint.bottom)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Brand.Radius.content, style: .continuous))
        }
    }
}

private struct ChatEmptyView: View {
    let state: CardState
    let hasKey: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .failed(let message) = state {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            } else {
                Text("Gemini Chat").font(.headline)
                Text(hasKey ? "Ask a question below to begin." : "Add a Gemini key in Preferences to start chatting.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Brand.Radius.content, style: .continuous))
    }
}

private struct SearchIdleView: View {
    let state: CardState
    let hasKey: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .loading: ProgressView("Preparing selection…")
            case .failed(let message): Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            default:
                Text(hasKey ? "Your selection is ready" : "Search with Google").font(.headline)
                Text(hasKey ? "Ask a question to search the selected region with Gemini." : "Selected text opens matching results. For images, Google Lens opens ready for you to attach the crop.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SelectionContextCardView: View {
    let crop: CGImage
    let card: ResearchCard
    let onRefine: () -> Void
    let onRemove: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button(action: onRefine) {
                HStack(spacing: 10) {
                    Image(decorative: crop, scale: 1).resizable().scaledToFit()
                        .frame(width: 72, height: 48)
                        .background(Color.black.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Selected context · click to refine").font(.caption).foregroundStyle(.secondary)
                        if let mode = card.selectionMode { Text(mode.rawValue).font(.caption2).foregroundStyle(.purple) }
                        if card.contextCrops.count > 1 {
                            Text("\(card.contextCrops.count) regions in this conversation").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }.buttonStyle(.plain)
            Button(action: onRemove) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("Remove selected image from this search")
        }
    }
}

private struct GoogleResultsContent: View {
    @ObservedObject var session: GoogleSession
    let hasKey: Bool
    let onUseGemini: () -> Void

    var body: some View {
        resultContent
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var resultContent: some View {
        switch session.phase {
        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                retryRow
                Spacer(minLength: 0)
            }
        case .refineFailed(_, let reason):
            VStack(alignment: .leading, spacing: 10) {
                Label(reason, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                HStack {
                    Button("Retry") { session.retry() }
                    Button("Use Google search field") { session.revealGoogleSearchBox() }
                }
                Spacer(minLength: 0)
            }
        case .needsUser(let message):
            VStack(alignment: .leading, spacing: 8) {
                Text(message).font(.caption).foregroundStyle(.orange)
                webContent
                retryRow
            }
        case .searching:
            ProgressView("Searching Google…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .preparingImage:
            ProgressView("Preparing selected image…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .uploading:
            ProgressView("Sending selected crop to Lens…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .refining:
            webContent
        case .textResults, .imageResults:
            webContent
        case .idle: EmptyView()
        }
    }
    private var retryRow: some View {
        HStack {
            Button("Retry") { session.retry() }
            if hasKey { Button("Use Gemini instead", action: onUseGemini) }
        }
    }
    private var webContent: some View {
        GoogleWebResultsView(session: session)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: Brand.Radius.content, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.content, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.7))
    }
}

private struct PanelContentView: View {
    let card: ResearchCard
    let cards: [ResearchCard]
    let cardCount: Int
    let crop: CGImage?
    @ObservedObject var webHost: WebHost
    @ObservedObject var googleSession: GoogleSession
    @ObservedObject var noticeState: PanelNoticeState
    let onRefine: () -> Void
    let onRefineItem: (UUID) -> Void
    let onAddContext: () -> Void
    let onActivateCard: (UUID) -> Void
    let onShowCardSwitcher: () -> Void
    let onRemoveContext: (UUID) -> Void
    let onDraftChange: (String) -> Void
    let onRouteChange: (Route) -> Void
    let onCloseBranch: () -> Void
    let onHide: () -> Void
    let onRemoveCrop: () -> Void
    let onClose: () -> Void
    let onOpenBrowser: () -> Void
    let onSend: (String, ResearchMode) -> Void
    let onUseGemini: () -> Void
    let onComposerClick: () -> Void
    @State private var prompt = ""
    @State private var railExpanded = false
    @State private var inspectedContextID: UUID?
    @State private var selectedChipForRemoval: UUID?
    @State private var modeRaw = Route.search.rawValue

    private var mode: ResearchMode { ResearchMode(rawValue: modeRaw) ?? .search }
    @AppStorage("geminiConnectionActive") private var geminiConnectionActive = false
    // Do not query Keychain while painting the default Google Search panel.
    // Reading the stored Gemini credential is deferred until the user chooses Chat.
    private var geminiActive: Bool { geminiConnectionActive }
    private var cardIndex: Int? { cards.firstIndex { $0.id == card.id } }
    private var previousCard: ResearchCard? { guard let i = cardIndex, i > 0 else { return nil }; return cards[i - 1] }
    private var nextCard: ResearchCard? { guard let i = cardIndex, i + 1 < cards.count else { return nil }; return cards[i + 1] }
    private var breadcrumbs: [ResearchCard] {
        let map = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        var result: [ResearchCard] = [], current: ResearchCard? = card
        while let node = current, result.count < ResearchWorkspace.hardCap {
            result.append(node)
            current = node.parentID.flatMap { map[$0] }
        }
        return result.reversed()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(nsImage: Brand.mark).resizable().renderingMode(.template)
                    .scaledToFit().frame(width: 18, height: 18).foregroundStyle(Brand.violet)
            ViewThatFits(in: .horizontal) {
                Text("Regalia").font(.system(size: 15, weight: .semibold, design: .rounded))
                    .fixedSize(horizontal: true, vertical: false).layoutPriority(2)
                EmptyView()
            }
                Spacer(minLength: 2)
                if cardCount > 1 {
                    Button(action: onShowCardSwitcher) { Image(systemName: "square.stack.3d.up") }
                        .buttonStyle(.bordered).controlSize(.small).help("Choose a research card")
                }
                Button(action: onAddContext) { Image(systemName: "plus") }
                    .buttonStyle(.bordered).controlSize(.small).help("Add context")
                Button { withAnimation(Motion.spring(Motion.reduce)) { railExpanded.toggle() } } label: {
                    Text("\(card.sequence) / \(cardCount)").font(.caption).foregroundStyle(.secondary)
                }.buttonStyle(.plain).help("Browse research cards")
                Button { if let parent = card.parentID { onActivateCard(parent) } else if let previousCard { onActivateCard(previousCard.id) } } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.bordered).controlSize(.small).disabled(card.parentID == nil && previousCard == nil)
                    .help("Previous research card")
                Button { if let child = cards.filter({ $0.parentID == card.id }).max(by: { $0.sequence < $1.sequence }) { onActivateCard(child.id) } else if let nextCard { onActivateCard(nextCard.id) } } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.bordered).controlSize(.small).disabled(!cards.contains(where: { $0.parentID == card.id }) && nextCard == nil)
                    .help("Next research card")
                Menu {
                    Button("Hide to edge", action: onHide)
                    Button("Close card", action: onClose)
                    Button("Close branch", role: .destructive, action: onCloseBranch)
                    Button("Open in browser", action: onOpenBrowser)
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton)
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.bordered).controlSize(.small).help("Close this research card")
            }
            .padding(.horizontal, PanelLayout.inset).frame(height: PanelLayout.headerHeight)
            Divider()
            if railExpanded, cardCount > 1 {
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        ForEach(breadcrumbs) { item in
                            if item.id != breadcrumbs.first?.id { Text("›").foregroundStyle(.tertiary) }
                            Button("Research \(item.sequence)") { onActivateCard(item.id) }
                                .buttonStyle(.plain).font(.caption2)
                        }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, PanelLayout.inset)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(cards) { item in
                                Button { onActivateCard(item.id) } label: {
                                    HStack(spacing: 6) {
                                        if item.isBusy { ProgressView().controlSize(.mini) }
                                        else if case .failed = item.state { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                                        else { Circle().fill(item.state == .done ? Color.accentColor : Color.secondary.opacity(0.35)).frame(width: 5, height: 5) }
                                        if item.parentID != nil { Text("↳").foregroundStyle(.secondary) }
                                        Text("\(item.sequence) · \(item.title)").lineLimit(1)
                                    }
                                    .font(.caption)
                                    .padding(.horizontal, 9).padding(.vertical, 6)
                                    .background(item.id == card.id ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06),
                                                in: RoundedRectangle(cornerRadius: Brand.Radius.chip, style: .continuous))
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, PanelLayout.inset).padding(.vertical, 3)
                    }
                }.frame(height: 64)
            }
            HStack(spacing: 8) {
                Text(statusTitle)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                Button("Refine", action: onRefine).buttonStyle(.bordered).controlSize(.small)
                Button("Add context", action: onAddContext).buttonStyle(.bordered).controlSize(.small)
            }
            .padding(.horizontal, PanelLayout.inset)
            .frame(height: 30)
            VStack(alignment: .leading, spacing: 4) {
                if let crop { SelectionContextCardView(crop: crop, card: card, onRefine: onRefine, onRemove: onRemoveCrop) }
                if card.crop == nil, !card.items.isEmpty {
                    Button("Refine selection", action: onRefine)
                        .buttonStyle(.borderless).tint(.accentColor)
                }
                if card.route == .chat, !card.messages.isEmpty {
                    ChatTranscriptView(messages: card.messages)
                } else if card.route == .chat {
                    ChatEmptyView(state: card.state, hasKey: geminiActive)
                } else if googleSession.phase == .idle {
                    SearchIdleView(state: card.state, hasKey: geminiActive)
                } else {
                    GoogleResultsContent(session: googleSession, hasKey: geminiActive,
                        onUseGemini: onUseGemini)
                }
                Spacer()
            }.padding(PanelLayout.resultInset)
                .background {
                    ZStack {
                        RoundedRectangle(cornerRadius: Brand.Radius.content, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                        if cardCount > 1 {
                            RoundedRectangle(cornerRadius: Brand.Radius.content, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.8).padding(-8)
                            RoundedRectangle(cornerRadius: Brand.Radius.content, style: .continuous)
                                .stroke(Color.primary.opacity(0.12), lineWidth: 0.8).padding(-4)
                        }
                    }
                }
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    if !card.items.isEmpty {
                        ScrollView(.horizontal, showsIndicators: card.items.count > 3) {
                            HStack(spacing: 5) {
                                ForEach(card.items) { item in
                                    HStack(spacing: 3) {
                                        Button { inspectedContextID = item.id } label: { contextChip(item) }
                                            .buttonStyle(.plain)
                                            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.chip)
                                                .stroke(selectedChipForRemoval == item.id ? Color.accentColor : .clear, lineWidth: 1.5))
                                            .help("Inspect context")
                                            .popover(isPresented: Binding(
                                                get: { inspectedContextID == item.id },
                                                set: { if !$0 { inspectedContextID = nil } }
                                            )) {
                                                contextInspector(item).padding(12).frame(maxWidth: 300)
                                            }
                                        Button { onRemoveContext(item.id) } label: { Image(systemName: "xmark.circle.fill") }
                                            .buttonStyle(.plain).help("Remove context")
                                    }
                                }
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        .frame(height: 32)
                        .accessibilityIdentifier("regalia.contexts")
                    }
                    ZStack(alignment: .topLeading) {
                        if prompt.isEmpty {
                            Text(mode == .search ? "Ask about this context…" : "Ask Gemini…")
                                .font(.system(size: 13)).foregroundStyle(.secondary).allowsHitTesting(false)
                                .padding(.top, 3)
                        }
                        ComposerTextView(text: $prompt,
                            placeholder: mode == .search ? "Ask about this context…" : "Ask Gemini…",
                            onSubmit: sendPrompt,
                            onBackspaceAtStart: {
                                if let selectedChipForRemoval {
                                    onRemoveContext(selectedChipForRemoval)
                                    self.selectedChipForRemoval = nil
                                } else {
                                    selectedChipForRemoval = card.items.last?.id
                                }
                            },
                            onEscape: onHide,
                            onFocus: onComposerClick)
                            .frame(minHeight: 22, maxHeight: googleSession.isAIModeActive ? 22 : 40)
                    }
                    .frame(maxWidth: .infinity, minHeight: 22,
                           maxHeight: googleSession.isAIModeActive ? 22 : 40, alignment: .topLeading)
                    .onChange(of: prompt) { _, value in
                        selectedChipForRemoval = nil
                        onDraftChange(value)
                    }
                    HStack(spacing: 8) {
                        Spacer(minLength: 4)
                        Picker("Route", selection: $modeRaw) {
                            Label("Search", systemImage: "magnifyingglass").tag(ResearchMode.search.rawValue)
                            Label("Chat", systemImage: "sparkles").tag(ResearchMode.chat.rawValue).disabled(!geminiActive)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 112)
                        .onChange(of: modeRaw) { _, value in onRouteChange(Route(rawValue: value) ?? .search) }
                        Button(action: sendPrompt) {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 25))
                                .frame(width: 30, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .tint(.accentColor)
                        .help(mode == .chat ? "Ask Gemini" : (crop != nil ? "Search this image" : "Search selected text"))
                        .disabled(card.isBusy || (prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && crop == nil && card.items.isEmpty))
                    }
                }
                .padding(8)
                .regaliaGlass(cornerRadius: Brand.Radius.composer, interactive: true)
            }
            .padding(.horizontal, PanelLayout.inset)
            .padding(.vertical, 4)
        }
        .background(Color.clear)
        .overlay(alignment: .top) {
            if let text = noticeState.text {
                HStack(spacing: 12) {
                    Text(text).font(.caption)
                    if noticeState.canUndo {
                        Button("Undo") { noticeState.undo?(); noticeState.dismiss() }
                            .buttonStyle(.borderless).tint(.accentColor)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .regaliaGlass(cornerRadius: 16)
                .padding(.top, 56)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(2)
            }
        }
        .onExitCommand { onHide() }
        .onAppear {
            prompt = card.draft
            modeRaw = card.route == .chat && geminiActive ? card.route.rawValue : Route.search.rawValue
            if modeRaw != card.route.rawValue { onRouteChange(.search) }
        }
        .onChange(of: card.id) { _, _ in
            prompt = card.draft
            modeRaw = card.route == .chat && geminiActive ? card.route.rawValue : Route.search.rawValue
            if modeRaw != card.route.rawValue { onRouteChange(.search) }
        }
        .onChange(of: geminiActive) { _, active in
            if !active, modeRaw == Route.chat.rawValue {
                modeRaw = Route.search.rawValue
                onRouteChange(.search)
            }
        }
    }

    private func attributedMessage(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text,
                               options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    private func sendPrompt() {
        let value = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty || crop != nil || !card.items.isEmpty else { return }
        onSend(value, mode)
        prompt = ""
        onDraftChange("")
    }

    private var statusTitle: String {
        if card.route == .search {
            switch googleSession.phase {
            case .searching: return "Searching Google…"
            case .preparingImage: return "Preparing image for Lens…"
            case .uploading: return "Sending crop to Google Lens…"
            case .refining: return "Updating results…"
            case .needsUser(_): return "Needs your action in Google Lens"
            case .failed(let message), .refineFailed(_, let message): return message
            case .textResults(_), .imageResults(_): return "Google results ready"
            case .idle: break
            }
        }
        switch card.state {
        case .loading: return "Preparing selection…"
        case .streaming: return "Streaming answer…"
        case .needsUserAction(_): return "Needs your check"
        case .failed(let message): return message
        case .done: return "Done"
        case .idle: break
        }
        return "Ready to research"
    }

    @ViewBuilder private func contextChip(_ item: ResearchContextItem) -> some View {
        switch item.payload {
        case .text(let text): Label(compactText(text), systemImage: "text.quote")
            .lineLimit(1).truncationMode(.middle).frame(maxWidth: 220, alignment: .leading).chipSurface()
        case .image(let asset):
            HStack(spacing: 4) { Image(decorative: asset.cgImage, scale: 1).resizable().scaledToFill().frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 5)); Text("Image").lineLimit(1) }.frame(maxWidth: 220, alignment: .leading).chipSurface()
        case .mixed(let text, let asset):
            HStack(spacing: 4) { Image(decorative: asset.cgImage, scale: 1).resizable().scaledToFill().frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 5)); Text(compactText(text)).lineLimit(1).truncationMode(.middle) }.frame(maxWidth: 220, alignment: .leading).chipSurface()
        }
    }

    private func compactText(_ text: String) -> String {
        guard text.count > 44 else { return text }
        return String(text.prefix(22)) + "…" + String(text.suffix(19))
    }

    @ViewBuilder private func contextInspector(_ item: ResearchContextItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch item.payload {
            case .text(let text):
                Text(text).font(.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            case .image(let image):
                Image(decorative: image.cgImage, scale: 1).resizable().scaledToFit().frame(maxHeight: 180)
            case .mixed(let text, let image):
                Image(decorative: image.cgImage, scale: 1).resizable().scaledToFit().frame(maxHeight: 180)
                Text(text).font(.body).textSelection(.enabled)
            }
            HStack {
                if case .image = item.payload {
                    EmptyView()
                } else {
                    Button("Copy") {
                    let text: String?
                    switch item.payload {
                    case .text(let value), .mixed(let value, _): text = value
                    case .image: text = nil
                    }
                    if let text {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    }
                }
                Button("Refine selection") { inspectedContextID = nil; onRefineItem(item.id) }
                Button("Remove") { inspectedContextID = nil; onRemoveContext(item.id) }
            }
        }
    }

    private var googleWebView: some View {
        GoogleWebResultsView(session: googleSession)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: Brand.Radius.content, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.content, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.7))
    }
}

private extension View {
    func chipSurface() -> some View {
        self.font(.caption).padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: Brand.Radius.chip))
    }
}

private struct GoogleWebResultsView: NSViewRepresentable {
    let session: GoogleSession
    func makeNSView(context: Context) -> WKWebView {
        session.webView.setAccessibilityIdentifier("regalia.results")
        session.webView.wantsLayer = true
        session.webView.layer?.cornerRadius = 14
        session.webView.layer?.cornerCurve = .continuous
        session.webView.layer?.masksToBounds = true
        return session.webView
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        DispatchQueue.main.async { session.fitContentToPanel() }
    }
}
