import SwiftUI
import AppKit

final class ComposerNSTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onBackspaceAtStart: (() -> Void)?
    var onEscape: (() -> Void)?
    var onFocus: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onFocus?()
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, !hasMarkedText() {
            if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                insertText("\n", replacementRange: selectedRange())
            } else {
                onSubmit?()
            }
            return
        }
        if event.keyCode == 51, selectedRange().length == 0,
           selectedRange().location == 0, !hasMarkedText() {
            onBackspaceAtStart?()
            return
        }
        if event.keyCode == 53, !hasMarkedText() { onEscape?(); return }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
}

final class ComposerScrollView: NSScrollView {
    override func mouseDown(with event: NSEvent) {
        if let editor = documentView as? ComposerNSTextView {
            editor.onFocus?()
            window?.makeFirstResponder(editor)
        }
        super.mouseDown(with: event)
    }
}

struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onSubmit: () -> Void
    var onBackspaceAtStart: () -> Void
    var onEscape: () -> Void
    var onFocus: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = ComposerNSTextView()
        view.delegate = context.coordinator
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 13)
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.minSize = NSSize(width: 0, height: 22)
        view.autoresizingMask = [.width]
        view.focusRingType = .none
        view.setAccessibilityLabel("Question")
        view.onSubmit = onSubmit
        view.onBackspaceAtStart = onBackspaceAtStart
        view.onEscape = onEscape
        view.onFocus = onFocus
        let scrollView = ComposerScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = .allowed
        scrollView.horizontalScrollElasticity = .none
        scrollView.setAccessibilityIdentifier("regalia.composer")
        scrollView.documentView = view
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let view = scrollView.documentView as? ComposerNSTextView else { return }
        if view.string != text, !view.hasMarkedText() { view.string = text }
        view.onSubmit = onSubmit
        view.onBackspaceAtStart = onBackspaceAtStart
        view.onEscape = onEscape
        view.onFocus = onFocus
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scrollView: NSScrollView, context: Context) -> CGSize? {
        guard let view = scrollView.documentView as? ComposerNSTextView else { return nil }
        let width = max(proposal.width ?? 200, 20)
        guard let textContainer = view.textContainer, let layoutManager = view.layoutManager else { return nil }
        textContainer.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let contentHeight = max(22, ceil(layoutManager.usedRect(for: textContainer).height))
        let visibleHeight = min(72, contentHeight)
        view.frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)
        return CGSize(width: width, height: visibleHeight)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        init(_ parent: ComposerTextView) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
}
