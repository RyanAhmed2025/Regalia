import Foundation
import CoreGraphics

struct GeminiProvider: SearchProvider {
    let kind = ProviderKind.gemini
    let model: String
    let grounding: Bool
    let history: [ChatMessage]
    let session: URLSession
    let keychainService: String

    static func checkConnection(key: String, model: String,
                                session: URLSession = .shared) async -> String {
        guard !key.isEmpty,
              model.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return "Enter a Gemini API key and model."
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "generativelanguage.googleapis.com"
        components.path = "/v1beta/models/\(model)"
        guard let url = components.url else { return "The model name is invalid." }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        do {
            let (_, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { return "Gemini did not respond." }
            if (200..<300).contains(response.statusCode) { return "Connected to Gemini" }
            return "Gemini connection failed (HTTP \(response.statusCode)). Check the key and model access."
        } catch {
            return "Gemini is unreachable. Check your internet connection."
        }
    }

    init(model: String = "gemini-2.5-flash", grounding: Bool = false,
         history: [ChatMessage] = [], session: URLSession = .shared,
         keychainService: String = Keychain.service) {
        self.model = model
        self.grounding = grounding
        self.history = history
        self.session = session
        self.keychainService = keychainService
    }

    func submit(_ input: SearchInput) -> AsyncStream<SearchEvent> {
        AsyncStream { continuation in
            let task = Task {
                guard let key = Keychain.read("gemini", service: keychainService) else {
                    continuation.yield(.failed("Add your Gemini API key in Preferences."))
                    continuation.finish()
                    return
                }
                guard let url = streamURL() else {
                    continuation.yield(.failed("The selected Gemini model name is invalid."))
                    continuation.finish()
                    return
                }
                var parts: [[String: Any]] = []
                let images = input.contextCrops.isEmpty ? input.crop.map { [$0] } ?? [] : input.contextCrops
                for crop in images {
                    guard let jpeg = ImageEncoder.jpeg(crop, maxEdge: 1600, quality: 0.85) else { continue }
                    parts.append(["inline_data": ["mime_type": "image/jpeg", "data": jpeg.base64EncodedString()]])
                }
                let prompt = [
                    input.parentContext.map { "Context from earlier research: \($0)" },
                    input.ocrText.map { "Text in the selected region:\n\($0)" },
                    input.prompt ?? "Explain what this is and why it matters."
                ].compactMap { $0 }.joined(separator: "\n\n")
                parts.append(["text": prompt])
                var contents: [[String: Any]] = history.map { message in
                    ["role": message.role == .user ? "user" : "model", "parts": [["text": message.text]]]
                }
                contents.append(["role": "user", "parts": parts])
                var body: [String: Any] = ["contents": contents]
                if grounding { body["tools"] = [["google_search": [String: Any]()]] }
                if model.hasPrefix("gemini-2.5-flash") {
                    body["generationConfig"] = [
                        "thinkingConfig": ["thinkingBudget": 0],
                        "maxOutputTokens": 1024
                    ]
                }

                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
                request.httpBody = try? JSONSerialization.data(withJSONObject: body)
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                        continuation.yield(.failed("Gemini returned HTTP \(http.statusCode)."))
                        continuation.finish()
                        return
                    }
                    var groundedSources: [(title: String, url: String)] = []
                    var seenSourceURLs = Set<String>()
                    for try await line in bytes.lines where line.hasPrefix("data: ") {
                        guard let data = line.dropFirst(6).data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let candidate = (json["candidates"] as? [[String: Any]])?.first else { continue }
                        let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
                        for part in parts {
                            if let text = part["text"] as? String { continuation.yield(.text(text)) }
                        }
                        if let metadata = candidate["groundingMetadata"] as? [String: Any],
                           let chunks = metadata["groundingChunks"] as? [[String: Any]] {
                            for chunk in chunks {
                                guard let web = chunk["web"] as? [String: Any],
                                      let uri = web["uri"] as? String,
                                      let url = URL(string: uri),
                                      ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                                      seenSourceURLs.insert(uri).inserted else { continue }
                                groundedSources.append((web["title"] as? String ?? url.host ?? "Source", uri))
                            }
                        }
                    }
                    if !groundedSources.isEmpty {
                        let citations = groundedSources.map { source in
                            let title = source.title.replacingOccurrences(of: "]", with: "\\]")
                            return "- [\(title)](<\(source.url)>)"
                        }.joined(separator: "\n")
                        continuation.yield(.text("\n\nSources\n\(citations)"))
                    }
                    continuation.yield(.finished)
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.yield(.failed("Network error. Check your connection."))
                    continuation.finish()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func streamURL() -> URL? {
        guard !model.isEmpty, model.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "generativelanguage.googleapis.com"
        components.path = "/v1beta/models/\(model):streamGenerateContent"
        components.queryItems = [URLQueryItem(name: "alt", value: "sse")]
        return components.url
    }
}
