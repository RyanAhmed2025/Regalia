import Vision
import CoreGraphics
import Foundation

struct RecognizedTextRegion: Identifiable {
    let id = UUID()
    let text: String
    let confidence: Float
    let normalizedBox: CGRect
}

final class TextRecognitionService {
    func recognize(_ image: CGImage, accurate: Bool, languages: [String] = []) async throws -> [RecognizedTextRegion] {
        Signposts.mark(accurate ? "ocrAccurateStarted" : "ocrFastStarted")
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = accurate ? .accurate : .fast
                request.usesLanguageCorrection = accurate
                if !languages.isEmpty { request.recognitionLanguages = languages }
                do {
                    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                    let regions = (request.results ?? []).compactMap { observation -> RecognizedTextRegion? in
                        guard let candidate = observation.topCandidates(1).first else { return nil }
                        return RecognizedTextRegion(text: candidate.string, confidence: candidate.confidence,
                                                    normalizedBox: observation.boundingBox)
                    }
                    Signposts.mark(accurate ? "ocrAccurateCompleted" : "ocrFastCompleted")
                    continuation.resume(returning: regions)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

extension Array where Element == RecognizedTextRegion {
    func text(in viewRect: CGRect, mapper: CoordinateMapper) -> String {
        filter { region in
            let box = mapper.viewRect(fromVisionNormalized: region.normalizedBox)
            let intersection = box.intersection(viewRect)
            return !intersection.isNull && intersection.width * intersection.height > 0.4 * box.width * box.height
        }
        .sorted { first, second in
            let firstY = first.normalizedBox.midY
            let secondY = second.normalizedBox.midY
            return abs(firstY - secondY) > 0.008
                ? firstY > secondY
                : first.normalizedBox.minX < second.normalizedBox.minX
        }
        .map(\.text)
        .joined(separator: "\n")
    }
}

enum SelectionMode: String, Equatable {
    case text = "Text"
    case visual = "Visual"
    case both = "Both"
    case mixed = "Mixed"
}

enum SelectionInterpreter {
    static func mode(text: String, regions: [RecognizedTextRegion], selection: CGRect,
                     mapper: CoordinateMapper) -> SelectionMode {
        let recognizedArea = regions.reduce(CGFloat.zero) { total, region in
            let box = mapper.viewRect(fromVisionNormalized: region.normalizedBox)
            let intersection = box.intersection(selection)
            return total + (intersection.isNull ? 0 : intersection.width * intersection.height)
        }
        let coverage = selection.width * selection.height > 0
            ? min(1, recognizedArea / (selection.width * selection.height)) : 0
        if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 { return .visual }
        if coverage > 0.6 && text.count >= 8 { return .text }
        return .mixed
    }
}
