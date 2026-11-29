import AppKit

@MainActor
final class ResearchCardsWindowController {
    private let window: NSWindow
    private let textView: NSTextView

    init() {
        let size = NSSize(width: 420, height: 360)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Regalia Research Cards (Debug)"
        textView = NSTextView(frame: NSRect(origin: .zero, size: size))
        textView.isEditable = false
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: size))
        scroll.hasVerticalScroller = true
        scroll.documentView = textView
        window.contentView = scroll
    }

    func show(cards: [ResearchCard], activeID: UUID?) {
        let lines = cards.map { card -> String in
            let parent = card.parentID.flatMap { id in cards.first { $0.id == id }?.sequence }
            let parentLabel = parent.map(String.init) ?? "root"
            let activeLabel = card.id == activeID ? "  ← active" : ""
            return "Card \(card.sequence) · parent \(parentLabel) · \(card.state)\(activeLabel)"
        }
        textView.string = lines.isEmpty ? "No research cards yet." : lines.joined(separator: "\n")
        window.center()
        window.makeKeyAndOrderFront(nil)
    }
}
