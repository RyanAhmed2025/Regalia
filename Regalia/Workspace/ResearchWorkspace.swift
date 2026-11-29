import Foundation
import CoreGraphics
import Combine

enum ProviderKind: String, Codable { case googleWeb, gemini }

enum CardState: Equatable {
    case idle, loading, streaming
    case needsUserAction(UserActionReason)
    case failed(String)
    case done
}

enum UserActionReason: Equatable { case consent, challenge, uploadClick, signIn }

struct ChatMessage: Identifiable, Equatable {
    enum Role: Equatable { case user, model }
    let id = UUID()
    let role: Role
    var text: String
}

final class ImageAsset: Equatable {
    let id = UUID()
    let cgImage: CGImage
    init(_ cgImage: CGImage) { self.cgImage = cgImage }
    static func == (lhs: ImageAsset, rhs: ImageAsset) -> Bool { lhs.id == rhs.id }
}

enum ContextPayload: Equatable {
    case text(String)
    case image(ImageAsset)
    case mixed(text: String, image: ImageAsset)
}

struct SelectionSource: Equatable {
    let frameID: UUID
    let viewRect: CGRect
    let displayID: UInt32
    let mode: SelectionMode
}

struct ResearchContextItem: Identifiable, Equatable {
    let id: UUID
    var payload: ContextPayload
    var source: SelectionSource
    var revision = 0
    var textPending = false
    var ocrConfidence: Float?
    init(id: UUID = UUID(), payload: ContextPayload, source: SelectionSource,
         textPending: Bool = false, ocrConfidence: Float? = nil) {
        self.id = id; self.payload = payload; self.source = source
        self.textPending = textPending; self.ocrConfidence = ocrConfidence
    }
}

enum Route: String, Codable { case search, chat }
enum TurnStatus: Equatable { case loading, streaming, needsUserAction(UserActionReason), failed(String), done }

struct ResearchTurn: Identifiable {
    let id = UUID()
    let route: Route
    let query: String
    let contexts: [ResearchContextItem]
    let startedAt = Date()
    var status: TurnStatus = .loading
    var answer = ""
    var webURL: URL?
}

struct ResultViewState: Equatable {
    var webInteractionState: Data?
    var chatScrollAnchor: UUID?
    var lastURL: URL?
}

struct ResearchCard: Identifiable {
    let id: UUID
    var parentID: UUID?
    let sequence: Int
    let createdAt = Date()
    var prompt = ""
    var selectedText: String?
    var selectionMode: SelectionMode?
    var crop: CGImage?
    var contextCrops: [CGImage] = []
    var provider: ProviderKind
    var state: CardState = .idle
    var messages: [ChatMessage] = []
    var generation = 0
    var route: Route = .search
    var items: [ResearchContextItem] = []
    var draft = ""
    var turns: [ResearchTurn] = []
    var view = ResultViewState()
    var isPinned = false

    var isBusy: Bool {
        guard let status = turns.last?.status else { return state == .loading || state == .streaming }
        return switch status { case .loading, .streaming, .needsUserAction: true; default: false }
    }

    var title: String {
        if let query = turns.last?.query, !query.isEmpty { return String(query.prefix(40)) }
        for item in items { if case .text(let text) = item.payload { return String(text.prefix(40)) } }
        return crop == nil && items.isEmpty ? "New research" : "Visual selection"
    }
}

@MainActor
final class ResearchWorkspace: ObservableObject {
    @Published private(set) var cards: [ResearchCard] = []
    @Published var activeID: UUID?
    static let softCap = 8
    static let hardCap = 16
    var maxCards = softCap
    private var counter = 0
    var onRemoved: (([UUID]) -> Void)?
    var onEvicted: (([ResearchCard]) -> Void)?

    struct ClosedRecord {
        let cards: [ResearchCard]
        let reparented: [UUID: UUID]
        let wasActive: UUID?
    }

    var active: ResearchCard? { cards.first { $0.id == activeID } }

    @discardableResult
    func addCard(parent: UUID?, provider: ProviderKind, crop: CGImage? = nil) -> ResearchCard {
        // Preserve the convenience API without ever returning a card that is not in
        // the workspace. Capacity-aware flows should call createCard and handle nil.
        if let card = createCard(parent: parent, provider: provider, crop: crop) { return card }
        // The legacy convenience method cannot express capacity failure. Return a
        // tracked card; invocation code uses createCard and handles the cap explicitly.
        return active ?? cards[cards.count - 1]
    }

    func createCard(parent: UUID?, provider: ProviderKind, crop: CGImage? = nil) -> ResearchCard? {
        guard cards.count < Self.hardCap else { return nil }
        counter += 1
        var card = ResearchCard(id: UUID(), parentID: parent, sequence: counter,
                                crop: crop, provider: provider)
        if let crop { card.contextCrops = [crop] }
        cards.append(card)
        activeID = card.id
        evictIfNeeded()
        return card
    }

    func update(_ id: UUID, _ change: (inout ResearchCard) -> Void) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        change(&cards[index])
    }

    func bumpGeneration(_ id: UUID) -> Int {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return -1 }
        cards[index].generation += 1
        return cards[index].generation
    }

    func isCurrent(_ id: UUID, generation: Int) -> Bool {
        cards.first { $0.id == id }?.generation == generation
    }

    func activate(_ id: UUID) {
        guard cards.contains(where: { $0.id == id }) else { return }
        activeID = id
    }

    func card(_ id: UUID) -> ResearchCard? { cards.first { $0.id == id } }
    func children(of id: UUID) -> [ResearchCard] { cards.filter { $0.parentID == id } }
    func siblings(of id: UUID) -> [ResearchCard] {
        guard let parent = card(id)?.parentID else { return cards.filter { $0.parentID == nil } }
        return children(of: parent)
    }
    func path(to id: UUID) -> [UUID] {
        var result: [UUID] = [], current: UUID? = id
        while let node = current, let item = card(node), result.count <= Self.hardCap + 1 {
            result.append(node); current = item.parentID
        }
        return result.reversed()
    }
    func depth(of id: UUID) -> Int { max(0, path(to: id).count - 1) }
    func descendants(of id: UUID) -> [ResearchCard] {
        var result: [ResearchCard] = [], pending = [id]
        while let node = pending.popLast() {
            let children = self.children(of: node); result.append(contentsOf: children)
            pending.append(contentsOf: children.map(\.id))
        }
        return result
    }

    @discardableResult
    func close(_ id: UUID, branch: Bool = false) -> ClosedRecord? {
        guard let target = card(id) else { return nil }
        var removed = [target]
        var reparented: [UUID: UUID] = [:]
        if branch { removed.append(contentsOf: descendants(of: id)) }
        else {
            for index in cards.indices where cards[index].parentID == id {
                reparented[cards[index].id] = id
                cards[index].parentID = target.parentID
            }
        }
        let removedIDs = Set(removed.map(\.id)), previousActive = activeID
        cards.removeAll { removedIDs.contains($0.id) }
        if let activeID, removedIDs.contains(activeID) {
            self.activeID = target.parentID.flatMap { parent in cards.contains { $0.id == parent } ? parent : nil }
                ?? cards.last?.id
        }
        onRemoved?(Array(removedIDs))
        return ClosedRecord(cards: removed, reparented: reparented, wasActive: previousActive)
    }

    func undoClose(_ record: ClosedRecord) {
        let existing = Set(cards.map(\.id))
        cards.append(contentsOf: record.cards.filter { !existing.contains($0.id) })
        cards.sort { $0.sequence < $1.sequence }
        for (child, oldParent) in record.reparented {
            update(child) { $0.parentID = record.cards.contains(where: { $0.id == oldParent }) ? oldParent : $0.parentID }
        }
        if let old = record.wasActive, cards.contains(where: { $0.id == old }) { activeID = old }
    }

    func closeAll() { cards.removeAll(); activeID = nil }

    private func evictIfNeeded() {
        while cards.count > min(maxCards, Self.hardCap) {
            let protected = Set([activeID].compactMap { $0 })
            guard let victim = cards.first(where: { !protected.contains($0.id) && !$0.isBusy && !$0.isPinned && $0.draft.isEmpty }) else { break }
            if let record = close(victim.id) { onEvicted?(record.cards) }
        }
    }

    func validate() -> [String] {
        var errors: [String] = []
        let ids = Set(cards.map(\.id))
        if ids.count != cards.count { errors.append("duplicate card ids") }
        if Set(cards.map(\.sequence)).count != cards.count { errors.append("duplicate card sequences") }
        for card in cards {
            if let parent = card.parentID, !ids.contains(parent) { errors.append("dangling parent") }
            if path(to: card.id).count > cards.count { errors.append("card cycle") }
        }
        if let activeID, !ids.contains(activeID) { errors.append("active card missing") }
        return errors
    }
}
