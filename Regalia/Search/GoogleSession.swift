import AppKit
import Combine
import WebKit
import os

enum SearchPhase: Equatable {
    case idle
    case searching
    case preparingImage
    case uploading
    case refining
    case textResults(query: String)
    case imageResults(query: String?)
    case needsUser(String)
    case refineFailed(query: String, reason: String)
    case failed(String)
}

@MainActor
final class GoogleSession: NSObject, ObservableObject {
    @Published private(set) var phase: SearchPhase = .idle
    @Published private(set) var currentQuery: String?
    @Published private(set) var isAIModeActive = false
    let webView: WKWebView

    private enum Intent {
        case text(String)
        case prepare(image: CGImage, query: String?)
        case upload(jpeg: Data, query: String?)
        case refine(query: String, jpeg: Data)
    }

    private var intent: Intent?
    private var image: Data?
    private var expected: WKNavigation?
    private var formPageReady = false
    private var generation = 0
    private var urlObservation: NSKeyValueObservation?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController.addUserScript(
            WKUserScript(source: GoogleScripts.chrome,
                         injectionTime: .atDocumentStart,
                         forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        // Request Google's narrow layout so the fixed-width result pane does not
        // fall back to a wide desktop page at 400–500 pt.
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) "
            + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
        webView.navigationDelegate = self
        webView.uiDelegate = self
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.checkRefinement()
                self?.updateAIModeState()
            }
        }
    }

    func search(text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              var components = URLComponents(string: "https://www.google.com/search") else {
            showError("Type a search first.")
            return
        }
        begin(.text(cleaned), phase: .searching, timeout: 25)
        image = nil
        currentQuery = cleaned
        components.queryItems = [URLQueryItem(name: "q", value: cleaned)]
        if isAIModeActive { components.queryItems?.append(URLQueryItem(name: "udm", value: "50")) }
        // Preserve literal plus signs (for example C++) in Google's query.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url, let navigation = webView.load(URLRequest(url: url)) else {
            showError("The search query could not be opened.")
            return
        }
        expected = navigation
    }

    func fitContentToPanel() {
        let width = webView.bounds.width
        guard width > 0 else { return }
        let scale = min(1, max(0.84, width / 430))
        if abs(webView.pageZoom - scale) > 0.015 { webView.pageZoom = scale }
    }

    private func updateAIModeState() {
        guard let url = webView.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            isAIModeActive = false
            return
        }
        isAIModeActive = components.queryItems?.contains(where: {
            $0.name == "udm" && $0.value == "50"
        }) == true || url.path.localizedCaseInsensitiveContains("/ai")
    }

    /// Submit the selected crop to Lens. A follow-up uses Lens's own result form
    /// so its image session stays attached to the next query.
    func search(jpeg: Data, query: String?) {
        let cleanedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = cleanedQuery?.isEmpty == false ? cleanedQuery : nil
        if jpeg == image, let normalizedQuery, case .imageResults = phase {
            refine(normalizedQuery, jpeg: jpeg)
            return
        }
        begin(.upload(jpeg: jpeg, query: normalizedQuery), phase: .uploading, timeout: 35)
        image = nil
        currentQuery = normalizedQuery
        formPageReady = false
        expected = webView.loadHTMLString("<!doctype html><html><body></body></html>",
                                          baseURL: URL(string: "https://lens.google.com/"))
        if expected == nil { showError("The Lens upload could not be started.") }
    }

    /// Encode large screen crops away from the main thread so the selection
    /// overlay can hand off immediately and the panel remains responsive.
    func search(image crop: CGImage, query: String?) {
        let cleanedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = cleanedQuery?.isEmpty == false ? cleanedQuery : nil
        generation &+= 1
        let token = generation
        intent = .prepare(image: crop, query: normalizedQuery)
        expected = nil
        webView.stopLoading()
        image = nil
        currentQuery = normalizedQuery
        formPageReady = false
        phase = .preparingImage
        armTimeout(seconds: 15)
        let encoding = Task.detached(priority: .userInitiated) { LensImage.jpeg(from: crop) }
        Task { [weak self] in
            let jpeg = await encoding.value
            guard let self, self.generation == token, self.phase == .preparingImage else { return }
            guard let jpeg else {
                self.showError("The selected image could not be encoded.")
                return
            }
            self.search(jpeg: jpeg, query: normalizedQuery)
        }
    }

    func retry() {
        switch intent {
        case .text(let query)?: search(text: query)
        case .prepare(let crop, let query)?: search(image: crop, query: query)
        case .upload(let jpeg, let query)?: image = nil; search(jpeg: jpeg, query: query)
        case .refine(let query, let jpeg)?: image = nil; search(jpeg: jpeg, query: query)
        case nil: break
        }
    }

    func revealGoogleSearchBox() {
        webView.evaluateJavaScript("document.documentElement.setAttribute('data-regalia-reveal','')")
    }

    func reset() {
        generation &+= 1
        webView.stopLoading()
        intent = nil
        image = nil
        expected = nil
        currentQuery = nil
        formPageReady = false
        phase = .idle
    }

    func pauseForSelection() {
        switch phase {
        case .searching, .preparingImage, .uploading, .refining:
            generation &+= 1
            webView.stopLoading()
            phase = .needsUser("Search paused for selection. Retry to continue.")
        default: break
        }
    }

    func restoreParked(interaction: Data?, url: URL?, phase restoredPhase: SearchPhase, query: String?) {
        if let interaction { webView.interactionState = interaction }
        else if let url { webView.load(URLRequest(url: url)) }
        currentQuery = query
        phase = restoredPhase
    }

    func showError(_ message: String) {
        generation &+= 1
        webView.stopLoading()
        phase = .failed(message)
    }

    private func begin(_ newIntent: Intent, phase newPhase: SearchPhase, timeout: UInt64) {
        generation &+= 1
        intent = newIntent
        expected = nil
        webView.stopLoading()
        phase = newPhase
        armTimeout(seconds: timeout)
    }

    private func armTimeout(seconds: UInt64) {
        let token = generation
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard let self, token == self.generation else { return }
            switch self.phase {
            case .searching, .preparingImage, .uploading:
                self.webView.stopLoading()
                self.phase = .failed("Google did not return results in time.")
            case .refining:
                if case .refine(let query, _)? = self.intent {
                    self.phase = .refineFailed(query: query, reason: "Google did not confirm the follow-up.")
                }
            default: break
            }
        }
    }

    private func refine(_ query: String, jpeg: Data) {
        generation &+= 1
        intent = .refine(query: query, jpeg: jpeg)
        currentQuery = query
        expected = nil
        phase = .refining
        armTimeout(seconds: 12)
        let token = generation
        webView.callAsyncJavaScript(GoogleScripts.refine,
                                    arguments: ["query": query],
                                    in: nil, in: .page) { [weak self] result in
            guard let self, token == self.generation, self.phase == .refining else { return }
            if (try? result.get()) as? String != "submitted" {
                self.phase = .refineFailed(query: query,
                                           reason: "Google's own search field was not ready.")
            }
        }
    }

    private func checkRefinement() {
        guard phase == .refining, !webView.isLoading,
              let url = webView.url,
              case .refine(let query, _)? = intent else { return }
        switch GooglePage.classify(url) {
        case .visualResults(let actualQuery) where GooglePage.sameQuery(actualQuery, query):
            phase = .imageResults(query: query)
        case .textResults(let actualQuery) where GooglePage.sameQuery(actualQuery, query):
            image = nil
            phase = .refineFailed(query: query, reason: "Google searched the text but dropped the image.")
        default: break
        }
    }

    private func submitUpload(jpeg: Data) {
        let token = generation
        webView.callAsyncJavaScript(GoogleScripts.upload,
                                    arguments: ["base64": jpeg.base64EncodedString()],
                                    in: nil, in: .page) { [weak self] result in
            guard let self, token == self.generation, self.phase == .uploading else { return }
            if (try? result.get()) as? String != "submitted" {
                self.phase = .failed("Lens could not prepare the selected crop.")
            }
        }
    }

    private func finish(_ url: URL) {
        let page = GooglePage.classify(url)
        let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.map(\.name).joined(separator: ",") ?? ""
        Logger(subsystem: "com.ryanahmed.Regalia", category: "google")
            .info("path=\(url.path, privacy: .public) params=\(names, privacy: .public)")

        switch page {
        case .consent:
            phase = .needsUser("Google requires a consent choice in this WebKit session.")
            return
        case .challenge:
            phase = .needsUser("Google requires a verification step. Complete it in the page, then retry.")
            return
        default: break
        }

        switch intent {
        case .text(let requestedQuery)?:
            if case .textResults(let resultQuery) = page,
               GooglePage.sameQuery(resultQuery, requestedQuery) {
                currentQuery = resultQuery
                phase = .textResults(query: resultQuery)
            } else {
                phase = .failed("Google did not return results for the requested query.")
            }
        case .prepare?:
            break
        case .upload(let jpeg, let query)?:
            guard case .visualResults = page else {
                phase = .failed("Lens did not confirm the selected image.")
                return
            }
            image = jpeg
            if let query { refine(query, jpeg: jpeg) }
            else { phase = .imageResults(query: nil) }
        case .refine?:
            checkRefinement()
        case nil:
            break
        }
    }

    private func fail(_ navigation: WKNavigation?, error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled
            || (nsError.domain == "WebKitErrorDomain" && nsError.code == 102) { return }
        if let expected, let navigation, navigation !== expected { return }
        phase = .failed("Google could not complete the search. Check the connection and retry.")
    }
}

extension GoogleSession: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if case .upload(let jpeg, _)? = intent, phase == .uploading, !formPageReady {
            guard navigation === expected else { return }
            formPageReady = true
            expected = nil
            submitUpload(jpeg: jpeg)
            return
        }
        if let expected, navigation !== expected { return }
        expected = nil
        guard let url = webView.url else { return }
        updateAIModeState()
        DispatchQueue.main.async { [weak self] in self?.fitContentToPanel() }
        switch phase {
        case .searching, .preparingImage, .uploading, .refining, .needsUser:
            finish(url)
        default:
            checkRefinement()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(navigation, error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        fail(navigation, error: error)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame,
           let http = response.response as? HTTPURLResponse,
           http.statusCode >= 400,
           http.url.map(GooglePage.classify) != .challenge {
            phase = .failed("Google returned HTTP \(http.statusCode).")
            return .cancel
        }
        return .allow
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        image = nil
        phase = .failed("The results view stopped. Retry the search.")
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme ?? "") {
            NSWorkspace.shared.open(url)
        }
        return nil
    }
}
