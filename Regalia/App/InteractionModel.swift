import Foundation

enum CaptureIntent: Equatable {
    case newCard(parent: UUID?)
    case addContext(card: UUID)
    case refine(card: UUID, item: UUID)
    enum Policy { case includePanel, tuckPanelFirst, reuseFrame }
    var policy: Policy {
        switch self {
        case .newCard: return .includePanel
        case .addContext: return .tuckPanelFirst
        case .refine: return .reuseFrame
        }
    }
}

enum PanelVisibility: Equatable { case closed, expanded, peeking }
enum Invocation: Equatable {
    case idle
    case capturing(token: UInt64, intent: CaptureIntent)
    case selecting(token: UInt64, intent: CaptureIntent)
    case committing(token: UInt64, intent: CaptureIntent)
}

struct InteractionState: Equatable {
    var invocation: Invocation = .idle
    var visibility: PanelVisibility = .closed
    var visibilityBeforeSelection: PanelVisibility = .closed
    var mode: SelectionMode = .both
    var queued: CaptureIntent?
    var lastAcceptedHotkey = -Double.infinity
    var nextToken: UInt64 = 1
}

enum InteractionAction {
    case hotkey(now: TimeInterval, activeCard: UUID?)
    case beginAddContext(card: UUID)
    case beginRefine(card: UUID, item: UUID)
    case captureFinished(token: UInt64, ok: Bool)
    case overlayCommitted(token: UInt64)
    case overlayCancelled(token: UInt64)
    case contractionFinished(token: UInt64)
    case environmentChanged
    case escapeInPanel
    case cycleMode(forward: Bool)
    case setMode(SelectionMode)
    case outsideClick(hideToEdge: Bool)
    case peekTabClicked
    case explicitHide
    case cardsChanged(hasCards: Bool)
}

enum SelectionCommitAction: Equatable {
    case search
    case addContext

    static func resolve(control: Bool, option: Bool) -> SelectionCommitAction {
        control && option ? .addContext : .search
    }
}

enum InteractionEffect: Equatable {
    case capture(token: UInt64, intent: CaptureIntent)
    case teardownOverlay
    case setVisibility(PanelVisibility)
    case playContraction(token: UInt64)
    case toast(String)
}

extension SelectionMode {
    func nextMode(forward: Bool = true) -> SelectionMode {
        let modes: [SelectionMode] = [.text, .visual, .both]
        let index = modes.firstIndex(of: self) ?? 0
        return modes[(index + (forward ? 1 : modes.count - 1)) % modes.count]
    }
}

func reduce(_ state: inout InteractionState, _ action: InteractionAction) -> [InteractionEffect] {
    func restoreVisibility() -> [InteractionEffect] {
        guard state.visibility != state.visibilityBeforeSelection else { return [] }
        state.visibility = state.visibilityBeforeSelection
        return [.setVisibility(state.visibility)]
    }
    func start(_ intent: CaptureIntent, now: TimeInterval?) -> [InteractionEffect] {
        if let now { state.lastAcceptedHotkey = now }
        switch state.invocation {
        case .capturing, .selecting: return []
        case .committing: state.queued = intent; return []
        case .idle: break
        }
        let token = state.nextToken; state.nextToken += 1
        state.invocation = .capturing(token: token, intent: intent)
        state.visibilityBeforeSelection = state.visibility
        var effects: [InteractionEffect] = []
        if intent.policy == .tuckPanelFirst, state.visibility == .expanded {
            state.visibility = .peeking; effects.append(.setVisibility(.peeking))
        }
        effects.append(.capture(token: token, intent: intent))
        return effects
    }

    switch action {
    case .hotkey(let now, let active):
        guard now - state.lastAcceptedHotkey >= 0.12 else { return [] }
        return start(.newCard(parent: state.visibility == .expanded ? active : nil), now: now)
    case .beginAddContext(let id): return start(.addContext(card: id), now: nil)
    case .beginRefine(let card, let item): return start(.refine(card: card, item: item), now: nil)
    case .captureFinished(let token, let ok):
        guard case .capturing(let current, let intent) = state.invocation, token == current else { return [] }
        guard ok else {
            state.invocation = .idle
            return restoreVisibility() + [.toast("Couldn't capture the screen. Check Screen Recording permission.")]
        }
        state.invocation = .selecting(token: token, intent: intent); return []
    case .overlayCommitted(let token):
        guard case .selecting(let current, let intent) = state.invocation, token == current else { return [] }
        state.invocation = .committing(token: token, intent: intent)
        state.visibility = .expanded
        return [.playContraction(token: token)]
    case .contractionFinished(let token):
        guard case .committing(let current, _) = state.invocation, token == current else { return [] }
        state.invocation = .idle
        var effects: [InteractionEffect] = [.teardownOverlay]
        if let queued = state.queued { state.queued = nil; effects += start(queued, now: nil) }
        return effects
    case .overlayCancelled(let token):
        switch state.invocation {
        case .capturing(let current, _), .selecting(let current, _):
            guard token == current else { return [] }
            state.invocation = .idle; return [.teardownOverlay] + restoreVisibility()
        default: return []
        }
    case .cycleMode(let forward): state.mode = state.mode.nextMode(forward: forward); return []
    case .setMode(let mode): state.mode = mode; return []
    case .environmentChanged:
        switch state.invocation {
        case .capturing, .selecting:
            state.invocation = .idle
            return [.teardownOverlay] + restoreVisibility() + [.toast("Selection cancelled because the display or Space changed.")]
        case .idle, .committing: return []
        }
    case .escapeInPanel:
        guard state.visibility == .expanded, state.invocation == .idle else { return [] }
        state.visibility = .peeking
        return [.setVisibility(.peeking)]
    case .outsideClick(let hide):
        guard hide, state.visibility == .expanded, state.invocation == .idle else { return [] }
        state.visibility = .peeking; return [.setVisibility(.peeking)]
    case .explicitHide:
        guard state.visibility == .expanded, state.invocation == .idle else { return [] }
        state.visibility = .peeking; return [.setVisibility(.peeking)]
    case .peekTabClicked:
        guard state.visibility == .peeking, state.invocation == .idle else { return [] }
        state.visibility = .expanded; return [.setVisibility(.expanded)]
    case .cardsChanged(let hasCards):
        let next: PanelVisibility = hasCards ? .expanded : .closed
        guard next != state.visibility else { return [] }
        state.visibility = next; return [.setVisibility(next)]
    }
}
