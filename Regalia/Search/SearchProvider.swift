import CoreGraphics
import Foundation

struct SearchInput {
    let sessionID: UUID
    var generation = 0
    var crop: CGImage?
    var contextCrops: [CGImage] = []
    var ocrText: String?
    var selectionMode: SelectionMode?
    var prompt: String?
    var parentContext: String?
}

enum SearchEvent {
    case navigate(URL)
    case stageUpload(URL)
    case text(String)
    case needsUserAction(UserActionReason)
    case finished
    case failed(String)
}

protocol SearchProvider {
    var kind: ProviderKind { get }
    func submit(_ input: SearchInput) -> AsyncStream<SearchEvent>
}

enum WebInterruption: Equatable { case consent, challenge }

enum ChallengeDetector {
    static func detect(url: URL?, title: String?) -> WebInterruption? {
        let urlText = url?.absoluteString.lowercased() ?? ""
        let titleText = title?.lowercased() ?? ""
        if urlText.contains("consent.google.") || urlText.contains("consent.youtube.") || titleText.contains("before you continue") {
            return .consent
        }
        if urlText.contains("google.com/sorry") || urlText.contains("/cdn-cgi/challenge") || urlText.contains("__cf_chl")
            || titleText.contains("just a moment") || titleText.contains("attention required")
            || titleText.contains("verify you are human") || titleText.contains("unusual traffic") {
            return .challenge
        }
        return nil
    }
}
