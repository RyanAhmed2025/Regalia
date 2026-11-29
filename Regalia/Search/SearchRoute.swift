import Foundation

/// What one explicit search action should do. Pure logic, so unit-test it.
enum SearchRoute: Equatable {
    case text(String)
    case visual(query: String?)
    case invalid(String)

    /// - isVisualSelection: true for image and mixed selections.
    /// - cropAttached: the crop chip is still shown (the user has not removed it).
    static func resolve(isVisualSelection: Bool,
                        cropAttached: Bool,
                        ocrText: String?,
                        prompt: String?) -> SearchRoute {
        let prompt = clean(prompt)
        let ocr = clean(ocrText)

        if isVisualSelection && cropAttached {
            // A typed prompt refines the image. It never replaces it.
            // OCR is not added as a query: Lens reads the pixels itself.
            return .visual(query: prompt)
        }
        if let query = prompt ?? ocr { return .text(query) }
        return .invalid("Type a search or select something first.")
    }

    private static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
