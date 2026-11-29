import AppKit
import KeyboardShortcuts
import CoreGraphics

extension KeyboardShortcuts.Name {
    static let invoke = Self("invokeRegalia")
    static let selectionMode = Self("cycleSelectionMode")
}

@MainActor
final class AppCoordinator {
    enum Phase { case idle, capturing, selecting, committing }
    private(set) var phase: Phase = .idle
    private let capture = ScreenCaptureService()
    private var overlay: OverlayWindowController?
    private var previousApp: NSRunningApplication?
    private let modifierHotkey = DefaultModifierHotkey()
    private let frameStore = FrameStore()
    let workspace = ResearchWorkspace()
    private let resultsPanel = PanelWindowController()
    private let setupWindow = SetupWindowController()
    private var selectionRects: [UUID: CGRect] = [:]
    private var frameIDs: [UUID: UUID] = [:]
    private var frameIDsByItem: [UUID: UUID] = [:]
    private var refiningCardID: UUID?
    private var refiningItemID: UUID?
    private var pendingContextAdd = false
    private var pendingRefineToken: UUID?
    private var refiningExpiredFrame = false
    private var captureToken: UUID?
    private var captureAfterTuck: (() -> Void)?
    private var environmentObservers: [NSObjectProtocol] = []
    private var initialSearchPending = Set<UUID>()
    private var queuedCapture = false
    private struct PendingClose {
        let record: ResearchWorkspace.ClosedRecord
        let token: UUID
    }
    private var pendingCloses: [UUID: PendingClose] = [:]

    func start() {
        UserDefaults.standard.register(defaults: ["invocationStyle": "rightOption", "hideToEdge": true])
        workspace.onEvicted = { [weak self] cards in
            self?.tearDownCards(cards.map(\.id), knownCards: cards)
        }
        let center = NotificationCenter.default
        environmentObservers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in self?.environmentChanged() })
        environmentObservers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: NSWorkspace.shared, queue: .main) { [weak self] _ in self?.environmentChanged() })
        environmentObservers.append(center.addObserver(forName: NSWorkspace.willSleepNotification,
            object: NSWorkspace.shared, queue: .main) { [weak self] _ in self?.environmentChanged() })
        KeyboardShortcuts.onKeyUp(for: .invoke) { [weak self] in
            Task { @MainActor in self?.hotkeyPressed() }
        }
        KeyboardShortcuts.onKeyUp(for: .selectionMode) { [weak self] in
            Task { @MainActor in
                guard let self, self.phase == .selecting else { return }
                self.overlay?.cycleMode()
            }
        }
        modifierHotkey.onInvoke = { [weak self] in self?.hotkeyPressed() }
        updateHotkeyMode()
    }

    func updateHotkeyMode() {
        let style = UserDefaults.standard.string(forKey: "invocationStyle") ?? "rightOption"
        modifierHotkey.configure(style: style)
        if KeyboardShortcuts.Name.invoke.shortcut == nil && style != "custom" {
            modifierHotkey.start()
        } else {
            modifierHotkey.stop()
        }
    }

    func hotkeyPressed() {
        Signposts.mark("hotkey")
        if phase == .committing { queuedCapture = true; return }
        if phase == .selecting {
            endOverlay(restoreFocus: false)
            refiningCardID = nil; refiningItemID = nil; pendingContextAdd = false
        } else if phase == .capturing {
            captureToken = nil; pendingRefineToken = nil; phase = .idle
        }
        if let pausedCard = resultsPanel.pauseActiveSearch() {
            workspace.bumpGeneration(pausedCard)
            workspace.update(pausedCard) { if $0.state == .streaming || $0.state == .loading { $0.state = .idle } }
            refreshPanel(for: pausedCard)
        }
        beginCapture()
    }

    func beginCapture() {
        beginCapture(addContext: false)
    }

    private func beginCapture(addContext: Bool) {
        if addContext, resultsPanel.isExpanded {
            pendingContextAdd = true
            refiningCardID = workspace.activeID
            refiningItemID = nil
        }
        if resultsPanel.isExpanded {
            captureAfterTuck = { [weak self] in self?.beginCaptureNow() }
            resultsPanel.hideForSelection { [weak self] in
                let pending = self?.captureAfterTuck
                self?.captureAfterTuck = nil
                pending?()
            }
            return
        }
        beginCaptureNow()
    }

    private func beginCaptureNow() {
        resultsPanel.suspendPeekForSelection()
        guard PermissionManager.hasScreenRecording else {
            pendingContextAdd = false
            refiningCardID = nil
            refiningItemID = nil
            resultsPanel.restorePeekAfterSelection()
            PermissionManager.promptAndExplain()
            return
        }
        phase = .capturing
        let token = UUID()
        captureToken = token
        previousApp = NSWorkspace.shared.frontmostApplication
        let screen = DisplayProvider.targetScreen()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, self.captureToken == token, self.phase == .capturing else { return }
            self.captureToken = nil
            self.phase = .idle
            self.previousApp = nil
            self.pendingContextAdd = false
            self.refiningCardID = nil
            self.refiningItemID = nil
            self.resultsPanel.restorePeekAfterSelection()
            self.resultsPanel.showNotice("Screen capture timed out. Try again.")
        }
        Task {
            do {
                Signposts.mark("captureRequested")
                let frame = try await capture.capture(screen: screen)
                guard captureToken == token, phase == .capturing else { return }
                captureToken = nil
                Signposts.mark("captureCompleted")
                presentOverlay(frame: frame, screen: screen)
            } catch {
                guard captureToken == token else { return }
                captureToken = nil
                phase = .idle
                pendingContextAdd = false
                refiningCardID = nil
                refiningItemID = nil
                resultsPanel.restorePeekAfterSelection()
                PermissionManager.report(error)
            }
        }
    }

    private func presentOverlay(frame: CapturedFrame, screen: NSScreen) {
        resultsPanel.suspendPeekForSelection()
        let controller = OverlayWindowController(frame: frame, screen: screen)
        configure(controller)
        overlay = controller
        phase = .selecting
        controller.show()
        Signposts.mark("overlayVisible")
    }

    private func configure(_ controller: OverlayWindowController) {
        var committedCard: (id: UUID, generation: Int)?
        var committedItemID: UUID?
        var isContextAppend = pendingContextAdd
        let savedMode = UserDefaults.standard.string(forKey: "selectionMode") ?? "Both"
        let defaultMode = UserDefaults.standard.string(forKey: "defaultSelectionMode") ?? "Both"
        controller.mode = SelectionMode(rawValue: defaultMode == "Last used" ? savedMode : defaultMode) ?? .both
        controller.onModeChanged = { mode in UserDefaults.standard.set(mode.rawValue, forKey: "selectionMode") }
        controller.onCancel = { [weak self] in
            guard let self else { return }
            let refining = self.refiningCardID
            self.endOverlay(restoreFocus: true)
            self.refiningCardID = nil
            self.refiningItemID = nil
            self.pendingContextAdd = false
            let expired = self.refiningExpiredFrame
            self.refiningExpiredFrame = false
            if let refining {
                self.presentPanel(for: refining)
                if expired { self.resultsPanel.showNotice("Original frame expired. Selection unchanged.") }
            }
        }
        controller.onCommit = { [weak self] capturedFrame, crop, rect in
            guard let self else { return }
            Signposts.mark("selectionCommitted")
            if let refiningID = self.refiningCardID {
                if isContextAppend { self.initialSearchPending.remove(refiningID) }
                if let target = self.refiningItemID,
                   let itemID = self.replaceContextItem(target, crop: crop, rect: rect, frame: capturedFrame, cardID: refiningID) {
                    committedItemID = itemID
                    self.endOverlay(restoreFocus: false)
                    self.refiningCardID = nil
                    self.refiningItemID = nil
                    self.presentPanel(for: refiningID)
                    if self.refiningExpiredFrame { self.resultsPanel.showNotice("Original frame expired. Selection updated.") }
                    self.refiningExpiredFrame = false
                } else {
                    committedItemID = self.appendContextCrop(crop, rect: rect, frame: capturedFrame, cardID: refiningID)
                }
                guard !isContextAppend else { return }
                let generation = self.workspace.bumpGeneration(refiningID)
                committedCard = (refiningID, generation)
                self.initialSearchPending.insert(refiningID)
                self.workspace.update(refiningID) { $0.state = .loading }
                self.refreshPanel(for: refiningID)
                let route = self.workspace.card(refiningID)?.route ?? .search
                if route == .search, controller.mode != .text {
                    self.initialSearchPending.remove(refiningID)
                    self.startGoogleSearch(for: refiningID)
                } else if route == .chat {
                    self.initialSearchPending.remove(refiningID)
                    if UserDefaults.standard.bool(forKey: "geminiConnectionActive") {
                        self.startGeminiSearch(for: refiningID, prompt: "Describe this selection and find useful visual context.")
                    } else {
                        self.workspace.update(refiningID) {
                            $0.state = .failed("Chat mode needs a connected Gemini key. Switch to Search or connect Gemini in Preferences.")
                        }
                        self.refreshPanel(for: refiningID)
                    }
                }
                return
            }
            let card: ResearchCard
            let generation: Int
            let parentID = self.resultsPanel.isExpanded ? self.workspace.activeID : nil
            guard let created = self.workspace.createCard(parent: parentID, provider: .googleWeb, crop: crop) else {
                self.endOverlay(restoreFocus: true)
                self.resultsPanel.showNotice("Close a research card to start another.")
                return
            }
            card = created
            self.workspace.update(card.id) {
                $0.route = Route(rawValue: UserDefaults.standard.string(forKey: "researchMode") ?? "search") ?? .search
            }
            self.phase = .committing
            generation = self.workspace.bumpGeneration(card.id)
            committedCard = (card.id, generation)
            self.selectionRects[card.id] = rect
            let frameID = self.frameStore.put(capturedFrame)
            self.frameIDs[card.id] = frameID
            let source = SelectionSource(frameID: frameID, viewRect: rect,
                                         displayID: capturedFrame.displayID, mode: controller.mode)
            let payload: ContextPayload = controller.mode == .text ? .text("") : .image(ImageAsset(crop))
            let item = ResearchContextItem(payload: payload, source: source,
                                           textPending: controller.mode == .text || controller.mode == .both)
            committedItemID = item.id
            self.frameIDsByItem[item.id] = frameID
            self.workspace.update(card.id) { $0.items = [item] }
            let sourceRect = rect.offsetBy(dx: capturedFrame.displayFrame.minX, dy: capturedFrame.displayFrame.minY)
            self.presentPanel(for: card.id, sourceRect: sourceRect, overlayWindow: controller.windowForFlight) {
                self.endOverlay(restoreFocus: false, runQueuedCapture: true)
            }
            self.initialSearchPending.insert(card.id)
            self.workspace.update(card.id) { $0.state = .loading }
            self.refreshPanel(for: card.id)
            // Image search uses the selected pixels directly. Start it on the
            // Enter action instead of waiting for OCR that cannot improve Lens.
            if controller.mode != .text,
               self.workspace.card(card.id)?.route == .search {
                self.initialSearchPending.remove(card.id)
                self.startGoogleSearch(for: card.id)
            }
        }
        controller.onAddContext = { [weak self, weak controller] capturedFrame, crop, rect in
            guard let self, let controller else { return }
            let cardID: UUID
            if let activeID = self.workspace.activeID {
                cardID = activeID
            } else if let card = self.workspace.createCard(parent: nil, provider: .googleWeb) {
                cardID = card.id
                self.workspace.update(cardID) { $0.state = .idle; $0.route = .search }
            } else {
                self.resultsPanel.showNotice("Close a research card to start another.")
                return
            }
            self.refiningCardID = cardID
            self.refiningItemID = nil
            self.pendingContextAdd = true
            isContextAppend = true
            controller.onCommit?(capturedFrame, crop, rect)
        }
        controller.onSettled = { [weak self] capturedFrame, crop, rect in
            guard let self, let refiningID = self.refiningCardID, !self.pendingContextAdd else { return }
            guard self.refiningItemID == nil else { return }
            let currentGeneration = self.workspace.cards.first(where: { $0.id == refiningID })?.generation ?? 0
            committedCard = (refiningID, currentGeneration)
            committedItemID = self.appendContextCrop(crop, rect: rect, frame: capturedFrame, cardID: refiningID)
        }
        controller.onRecognizedText = { [weak self] text, selectionMode in
            guard let self, let committedCard,
                  self.workspace.isCurrent(committedCard.id, generation: committedCard.generation) else { return }
            let selectedMode: SelectionMode
            switch controller.mode {
            case .text: selectedMode = .text
            case .visual: selectedMode = .visual
            case .both: selectedMode = text.isEmpty ? .visual : .mixed
            case .mixed: selectedMode = selectionMode
            }
            self.workspace.update(committedCard.id) { card in
                card.selectedText = selectedMode == .visual ? nil : text
                card.selectionMode = selectedMode
                if let committedItemID, let index = card.items.firstIndex(where: { $0.id == committedItemID }) {
                    let crop = card.crop
                    if selectedMode == .text {
                        card.items[index].payload = .text(text)
                    } else if let crop {
                        if selectedMode == .mixed, !text.isEmpty {
                            card.items[index].payload = .mixed(text: text, image: ImageAsset(crop))
                        } else {
                            card.items[index].payload = .image(ImageAsset(crop))
                        }
                    }
                    let frameID = self.frameIDsByItem[card.items[index].id] ?? self.frameIDs[committedCard.id] ?? UUID()
                    let displayID = self.frameStore.frame(frameID)?.displayID ?? 0
                    card.items[index].source = SelectionSource(frameID: frameID,
                        viewRect: self.selectionRects[committedCard.id] ?? .zero, displayID: displayID, mode: selectedMode)
                }
                card.contextCrops = card.items.compactMap { item in
                    switch item.payload {
                    case .image(let image), .mixed(_, let image): return image.cgImage
                    case .text: return nil
                    }
                }
                card.crop = card.contextCrops.last
                card.selectedText = card.items.compactMap { item in
                    switch item.payload {
                    case .text(let value), .mixed(let value, _): return value
                    case .image: return nil
                    }
                }.joined(separator: "\n")
            }
            self.refreshPanel(for: committedCard.id)
            if isContextAppend {
                self.initialSearchPending.remove(committedCard.id)
            } else {
                guard self.initialSearchPending.remove(committedCard.id) != nil else { return }
                guard !self.resultsPanel.composerWasManuallyClicked else { return }
            }
            if isContextAppend { return }
            let route = self.workspace.card(committedCard.id)?.route ?? .search
            if route == .chat, Keychain.read("gemini") != nil {
                self.startGeminiSearch(for: committedCard.id, prompt: "Describe this selection and find useful visual context.")
            } else if route == .chat {
                self.workspace.update(committedCard.id) {
                    $0.state = .failed("Chat mode needs a connected Gemini key. Switch to Search or add a key in Preferences.")
                }
                self.refreshPanel(for: committedCard.id)
            } else if selectedMode == .text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.workspace.update(committedCard.id) { $0.prompt = text; $0.state = .idle }
                self.refreshPanel(for: committedCard.id)
                guard !self.resultsPanel.composerWasManuallyClicked else { return }
                let selectedCardID = committedCard.id
                let selectedGeneration = committedCard.generation
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let self,
                          self.workspace.isCurrent(selectedCardID, generation: selectedGeneration),
                          !self.resultsPanel.composerWasManuallyClicked else { return }
                    self.startGoogleSearch(for: selectedCardID, prompt: text)
                }
            } else {
                self.startGoogleSearch(for: committedCard.id)
            }
        }
    }

    @discardableResult
    private func appendContextCrop(_ crop: CGImage, rect: CGRect, frame: CapturedFrame, cardID: UUID) -> UUID? {
        guard workspace.cards.contains(where: { $0.id == cardID }) else { return nil }
        let frameID = frameStore.put(frame)
        let item = ResearchContextItem(payload: .image(ImageAsset(crop)),
            source: SelectionSource(frameID: frameID, viewRect: rect, displayID: frame.displayID, mode: .visual))
        frameIDsByItem[item.id] = frameID
        workspace.update(cardID) {
            $0.crop = crop
            $0.contextCrops.append(crop)
            $0.selectedText = nil
            $0.selectionMode = nil
            frameIDs[cardID] = frameID
            $0.items.append(item)
        }
        selectionRects[cardID] = rect
        refiningCardID = nil
        refiningItemID = nil
        pendingContextAdd = false
        endOverlay(restoreFocus: false)
        presentPanel(for: cardID)
        return item.id
    }

    func showWebSetup() { setupWindow.show() }
    func updatePanelDismissBehavior() { resultsPanel.updateDismissBehavior() }
    func updatePanelStyle() { resultsPanel.updatePanelStyle() }

    private func presentPanel(for cardID: UUID, sourceRect: CGRect? = nil,
                              overlayWindow: NSWindow? = nil, completion: @escaping () -> Void = {}) {
        guard let card = workspace.cards.first(where: { $0.id == cardID }) else { return }
        let frame = frameIDs[cardID].flatMap { frameStore.frame($0) }
        let screen = frame.flatMap { captured in
            NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == captured.displayID
            })
        } ?? NSScreen.main ?? NSScreen.screens[0]
        resultsPanel.show(card: card, cards: workspace.cards, cardCount: workspace.cards.count, screen: screen, crop: card.crop,
                          onRefine: { [weak self] in
                              self?.refine(cardID)
                          },
                          onRefineItem: { [weak self] itemID in
                              self?.refine(cardID, itemID: itemID)
                          },
                          onAddContext: { [weak self] in
                              guard let self else { return }
                              self.refiningCardID = cardID
                              self.refiningItemID = nil
                              self.pendingContextAdd = true
                              self.resultsPanel.hideForSelection { [weak self] in
                                  self?.beginCapture(addContext: true)
                              }
                          },
                          onActivateCard: { [weak self] id in
                              guard let self else { return }
                              self.workspace.activate(id)
                              self.presentPanel(for: id)
                          },
                          onRemoveContext: { [weak self] itemID in
                              guard let self else { return }
                              self.workspace.update(cardID) { card in
                                  if let frameID = self.frameIDsByItem.removeValue(forKey: itemID) { self.frameStore.remove(frameID) }
                                  card.items.removeAll { $0.id == itemID }
                                  card.contextCrops = card.items.compactMap { item in
                                      switch item.payload {
                                      case .image(let image), .mixed(_, let image): return image.cgImage
                                      case .text: return nil
                                      }
                                  }
                                  card.crop = card.contextCrops.last
                                  card.selectedText = card.items.compactMap { item in
                                      switch item.payload { case .text(let text), .mixed(let text, _): return text; case .image: return nil }
                                  }.joined(separator: "\n")
                              }
                              self.refreshPanel(for: cardID)
                          },
                          onDraftChange: { [weak self] draft in
                              self?.workspace.update(cardID) { $0.draft = draft }
                          },
                          onRouteChange: { [weak self] route in
                              self?.workspace.update(cardID) { $0.route = route }
                          },
                          onHide: { [weak self] in self?.resultsPanel.hidePanelToEdge() },
                          onCloseBranch: { [weak self] in
                              guard let self else { return }
                              self.closeResearch(cardID, branch: true)
                          },
                          onClose: { [weak self] in
                              guard let self else { return }
                              self.closeResearch(cardID, branch: false)
                          },
                          onRemoveCrop: { [weak self] in
                              guard let self else { return }
                              self.workspace.update(cardID) { card in
                                  if let imageItem = card.items.last(where: {
                                      if case .image = $0.payload { return true }
                                      if case .mixed = $0.payload { return true }
                                      return false
                                  }) {
                                      card.items.removeAll { $0.id == imageItem.id }
                                      if let frameID = self.frameIDsByItem.removeValue(forKey: imageItem.id) { self.frameStore.remove(frameID) }
                                  }
                                  card.contextCrops = card.items.compactMap { item in
                                      switch item.payload {
                                      case .image(let image), .mixed(_, let image): return image.cgImage
                                      case .text: return nil
                                      }
                                  }
                                  card.crop = card.contextCrops.last
                                  card.selectedText = card.items.compactMap { item in
                                      switch item.payload { case .text(let text), .mixed(let text, _): return text; case .image: return nil }
                                  }.joined(separator: "\n")
                              }
                              self.refreshPanel(for: cardID)
                          },
                          onSend: { [weak self] prompt, mode in
                              guard let self else { return }
                              if mode == .chat, Keychain.read("gemini") != nil {
                                  self.startGeminiSearch(for: cardID, prompt: prompt)
                              } else if mode == .chat {
                                  self.workspace.update(cardID) {
                                      $0.state = .failed("Chat mode needs a connected Gemini key. Switch to Search or add a key in Preferences.")
                                  }
                                  self.refreshPanel(for: cardID)
                              } else {
                                  self.startGoogleSearch(for: cardID, prompt: prompt)
                              }
                          },
                          onUseGemini: { [weak self] in self?.startGeminiSearch(for: cardID) },
                          sourceRect: sourceRect, overlayWindow: overlayWindow, completion: completion)
    }

    private func startGoogleSearch(for cardID: UUID, prompt: String? = nil) {
        guard workspace.cards.contains(where: { $0.id == cardID }) else { return }
        if let prompt { workspace.update(cardID) { $0.prompt = prompt } }
        guard let current = workspace.cards.first(where: { $0.id == cardID }) else { return }
        let input = SearchInput(sessionID: current.id, generation: current.generation,
                                crop: current.crop, ocrText: current.selectedText,
                                selectionMode: current.selectionMode, prompt: prompt)
        resultsPanel.searchGoogle(input)
    }

    private func startGeminiSearch(for cardID: UUID, prompt: String? = nil) {
        guard let card = workspace.cards.first(where: { $0.id == cardID }) else { return }
        let question = (prompt ?? card.prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        resultsPanel.requestGeminiConsent { [weak self] accepted in
            guard let self, accepted,
                  let current = self.workspace.cards.first(where: { $0.id == cardID }) else { return }
            let generation = self.workspace.bumpGeneration(cardID)
            self.workspace.update(cardID) {
                $0.prompt = question
                $0.provider = .gemini
                $0.state = .streaming
                $0.messages.append(ChatMessage(role: .user, text: question.isEmpty ? "Describe this selection and find useful visual context." : question))
                $0.messages.append(ChatMessage(role: .model, text: ""))
            }
            self.refreshPanel(for: cardID)
            guard let updated = self.workspace.cards.first(where: { $0.id == cardID }) else { return }
            let input = SearchInput(sessionID: current.id, generation: generation,
                                    crop: updated.crop, contextCrops: updated.contextCrops,
                                    ocrText: updated.selectedText,
                                    prompt: question.isEmpty ? "Describe this selection and find useful visual context." : question,
                                    parentContext: updated.parentID.flatMap { parentID in
                                        self.workspace.cards.first(where: { $0.id == parentID })?.messages.last(where: { $0.role == .model })?.text
                                    })
            let history = Array(updated.messages.dropLast(2))
            self.resultsPanel.searchGemini(input, history: history, onText: { [weak self] text in
                guard let self, self.workspace.isCurrent(cardID, generation: generation) else { return }
                self.workspace.update(cardID) { card in
                    if let index = card.messages.lastIndex(where: { $0.role == .model }) { card.messages[index].text += text }
                    card.state = .streaming
                }
                self.refreshPanel(for: cardID)
            }, onFailure: { [weak self] message in
                guard let self, self.workspace.isCurrent(cardID, generation: generation) else { return }
                self.workspace.update(cardID) { $0.state = .failed(message) }
                self.refreshPanel(for: cardID)
            }, onComplete: { [weak self] in
                guard let self, self.workspace.isCurrent(cardID, generation: generation) else { return }
                self.workspace.update(cardID) { $0.state = .done }
                self.refreshPanel(for: cardID)
            })
        }
    }

    private func refreshPanel(for cardID: UUID) {
        guard let card = workspace.cards.first(where: { $0.id == cardID }) else { return }
        resultsPanel.update(card: card, cards: workspace.cards, cardCount: workspace.cards.count, crop: card.crop)
    }

    private func tearDownCards(_ ids: [UUID], knownCards: [ResearchCard] = []) {
        for id in ids {
            resultsPanel.removeSession(for: id)
            if let frameID = frameIDs.removeValue(forKey: id) { frameStore.remove(frameID) }
            selectionRects[id] = nil
            let items = workspace.card(id)?.items ?? knownCards.first(where: { $0.id == id })?.items ?? []
            for item in items {
                if let frameID = frameIDsByItem.removeValue(forKey: item.id) { frameStore.remove(frameID) }
            }
        }
    }

    private func closeResearch(_ cardID: UUID, branch: Bool) {
        guard let record = workspace.close(cardID, branch: branch) else { return }
        let token = UUID()
        pendingCloses[token] = PendingClose(record: record, token: token)
        if let activeID = workspace.activeID { presentPanel(for: activeID) }
        let closedSequence = record.cards.first(where: { $0.id == cardID })?.sequence ?? 0
        resultsPanel.showUndoNotice("Closed Research \(closedSequence)") { [weak self] in
            guard let self, let pending = self.pendingCloses.removeValue(forKey: token), pending.token == token else { return }
            self.workspace.undoClose(pending.record)
            if let activeID = self.workspace.activeID { self.presentPanel(for: activeID) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, let pending = self.pendingCloses.removeValue(forKey: token), pending.token == token else { return }
            self.tearDownCards(pending.record.cards.map(\.id), knownCards: pending.record.cards)
            if self.workspace.cards.isEmpty { self.resultsPanel.close() }
        }
    }

    private func refine(_ cardID: UUID, itemID: UUID? = nil) {
        guard phase == .idle, let card = workspace.card(cardID) else { return }
        let target = itemID.flatMap { id in card.items.first(where: { $0.id == id }) } ?? card.items.last
        let frameID = target?.source.frameID ?? frameIDs[cardID]
        if let frameID, let frame = frameStore.frame(frameID),
           let screen = NSScreen.screens.first(where: {
               ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == frame.displayID
           }) {
            beginRefineOverlay(cardID: cardID, itemID: target?.id, frame: frame, screen: screen,
                               rect: target?.source.viewRect ?? selectionRects[cardID])
            return
        }
        guard PermissionManager.hasScreenRecording else { PermissionManager.promptAndExplain(); return }
        let targetScreen = target.flatMap { item in
            NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == item.source.displayID
            })
        } ?? NSScreen.main
        guard let targetScreen else {
            resultsPanel.showNotice("Original screen is unavailable. Select a new region to continue.")
            return
        }
        let token = UUID()
        pendingRefineToken = token
        phase = .capturing
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, self.pendingRefineToken == token, self.phase == .capturing else { return }
            self.pendingRefineToken = nil; self.phase = .idle
            self.resultsPanel.showNotice("Screen capture timed out. Try again.")
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let fresh = try await self.capture.capture(screen: targetScreen)
                guard self.pendingRefineToken == token, self.phase == .capturing,
                      self.workspace.card(cardID) != nil else { return }
                self.pendingRefineToken = nil
                self.beginRefineOverlay(cardID: cardID, itemID: target?.id, frame: fresh,
                    screen: targetScreen, rect: target?.source.viewRect ?? self.selectionRects[cardID], expired: true)
            } catch {
                guard self.pendingRefineToken == token else { return }
                self.pendingRefineToken = nil
                self.phase = .idle
                self.resultsPanel.showNotice("Couldn't reopen that selection. Check Screen Recording permission.")
            }
        }
    }

    private func beginRefineOverlay(cardID: UUID, itemID: UUID?, frame: CapturedFrame,
                                    screen: NSScreen, rect: CGRect?, expired: Bool = false) {
        refiningCardID = cardID
        refiningItemID = itemID
        refiningExpiredFrame = expired
        phase = .selecting
        previousApp = NSWorkspace.shared.frontmostApplication
        resultsPanel.hideForSelection { [weak self] in
            guard let self, self.phase == .selecting, self.workspace.card(cardID) != nil else { return }
            self.resultsPanel.suspendPeekForSelection()
            let controller = OverlayWindowController(frame: frame, screen: screen, selection: rect)
            self.configure(controller)
            if let itemID, let sourceMode = self.workspace.card(cardID)?.items.first(where: { $0.id == itemID })?.source.mode {
                controller.mode = sourceMode == .mixed ? .both : sourceMode
            }
            self.overlay = controller
            controller.show()
        }
    }

    @discardableResult
    private func replaceContextItem(_ itemID: UUID, crop: CGImage, rect: CGRect,
                                    frame: CapturedFrame, cardID: UUID) -> UUID? {
        guard let card = workspace.card(cardID), card.items.contains(where: { $0.id == itemID }) else { return nil }
        let frameID = frameStore.put(frame)
        frameIDsByItem[itemID] = frameID
        let oldFrameID = card.items.first(where: { $0.id == itemID })?.source.frameID
        workspace.update(cardID) { current in
            guard let index = current.items.firstIndex(where: { $0.id == itemID }) else { return }
            let old = current.items[index]
            current.items[index].payload = .image(ImageAsset(crop))
            current.items[index].source = SelectionSource(frameID: frameID, viewRect: rect,
                displayID: frame.displayID, mode: .visual)
            current.items[index].revision = old.revision + 1
            current.items[index].textPending = false
            current.items[index].ocrConfidence = nil
            current.contextCrops = current.items.compactMap { item in
                switch item.payload { case .image(let image), .mixed(_, let image): return image.cgImage; case .text: return nil }
            }
            current.crop = current.contextCrops.last
            current.selectedText = current.items.compactMap { item in
                switch item.payload { case .text(let value), .mixed(let value, _): return value; case .image: return nil }
            }.joined(separator: "\n")
        }
        if let oldFrameID, oldFrameID != frameID { frameStore.remove(oldFrameID) }
        selectionRects[cardID] = rect
        frameIDs[cardID] = frameID
        return itemID
    }

    func endOverlay(restoreFocus: Bool, runQueuedCapture: Bool = false) {
        overlay?.close(); overlay = nil
        resultsPanel.restorePeekAfterSelection()
        phase = .idle
        if restoreFocus { previousApp?.activate() }
        previousApp = nil
        if runQueuedCapture, queuedCapture {
            queuedCapture = false
            beginCapture()
        }
    }

    private func environmentChanged() {
        guard phase == .capturing || phase == .selecting else { return }
        captureToken = nil
        pendingRefineToken = nil
        let refining = refiningCardID
        endOverlay(restoreFocus: true)
        refiningCardID = nil; refiningItemID = nil; pendingContextAdd = false
        if let refining { presentPanel(for: refining) }
        resultsPanel.showNotice("Selection cancelled because the display, Space, or sleep state changed.")
    }
}
