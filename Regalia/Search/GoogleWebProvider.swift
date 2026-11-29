import Foundation
import CoreGraphics

struct GoogleWebProvider: SearchProvider {
    let kind = ProviderKind.googleWeb
    let prefs: PreferencesStore

    func submit(_ input: SearchInput) -> AsyncStream<SearchEvent> {
        AsyncStream { continuation in
            let query = [input.prompt?.isEmpty == false ? input.prompt : input.ocrText].compactMap { $0 }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let shouldSearchText = input.prompt?.isEmpty == false || input.crop == nil || input.selectionMode == .text
            if shouldSearchText, !query.isEmpty, let url = searchURL(query: query, template: prefs.textURLTemplate) {
                continuation.yield(.navigate(url))
            } else if let crop = input.crop, let file = ImageEncoder.writeTempPNG(crop),
               let url = URL(string: prefs.lensEntryURL) {
                continuation.yield(.stageUpload(file))
                continuation.yield(.navigate(url))
                continuation.yield(.needsUserAction(.uploadClick))
            } else if !query.isEmpty, let url = searchURL(query: query, template: prefs.textURLTemplate) {
                continuation.yield(.navigate(url))
            } else {
                continuation.yield(.failed("Nothing to search."))
            }
            continuation.finish()
        }
    }

    private func searchURL(query: String, template: String) -> URL? {
        guard template.contains("{q}") else { return nil }
        let safeCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: safeCharacters) else { return nil }
        return URL(string: template.replacingOccurrences(of: "{q}", with: encoded))
    }
}
