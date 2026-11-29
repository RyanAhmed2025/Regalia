import SwiftUI
import WebKit
import Combine

@MainActor
final class WebHost: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    var pendingUploadURL: URL?
    private var stagedUploadURL: URL?
    @Published private(set) var interruption: WebInterruption?
    @Published private(set) var hasLoadedPage = false
    @Published private(set) var waitingForUploadClick = false
    @Published private(set) var pendingQuestion: String?
    @Published private(set) var statusMessage: String?
    @Published private(set) var geminiText = ""
    @Published private(set) var showingGemini = false
    @Published private(set) var showingGoogle = false
    @Published private(set) var currentQuery: String?
    @Published private(set) var isLoading = false
    var onInterruption: ((WebInterruption?) -> Void)?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    func beginGoogle(query: String?) {
        showingGemini = false
        showingGoogle = true
        geminiText = ""
        currentQuery = query
        statusMessage = "Searching Google…"
        isLoading = true
    }

    func load(_ url: URL) {
        hasLoadedPage = true
        webView.load(URLRequest(url: url))
    }

    func stageUpload(_ url: URL, question: String? = nil) {
        if let stagedUploadURL { try? FileManager.default.removeItem(at: stagedUploadURL) }
        pendingUploadURL = url
        stagedUploadURL = url
        waitingForUploadClick = true
        pendingQuestion = question
        statusMessage = "Preparing the selected image for Google Lens…"
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        interruption = ChallengeDetector.detect(url: webView.url, title: webView.title)
        if let interruption {
            statusMessage = interruption == .consent ? "Complete Google's consent step here." : "Google needs a quick check. Complete it here yourself."
        } else if waitingForUploadClick {
            statusMessage = "Google Lens is ready. Choose Upload to attach the selected crop."
        } else {
            statusMessage = "Google results ready"
        }
        onInterruption?(interruption)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        statusMessage = "Searching Google…"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        statusMessage = "Google could not open this search. Check your connection and try again."
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        statusMessage = "Google search stopped. Try sending the query again."
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, let scheme = url.scheme,
           !["http", "https", "about"].contains(scheme) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        if action.targetFrame == nil, let url = action.request.url {
            webView.load(URLRequest(url: url))
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        if let upload = pendingUploadURL {
            pendingUploadURL = nil
            waitingForUploadClick = false
            completionHandler([upload])
            statusMessage = "Image attached · waiting for Google Lens results…"
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.begin { response in completionHandler(response == .OK ? panel.urls : nil) }
    }

    func openCurrentPageInBrowser() {
        if let url = webView.url { NSWorkspace.shared.open(url) }
    }

    func setStatus(_ message: String) { statusMessage = message }

    func beginGemini() {
        hasLoadedPage = true
        showingGemini = true
        showingGoogle = false
        isLoading = false
        geminiText = ""
        statusMessage = "Sending to Gemini…"
    }

    func prepareForGoogle() {
        showingGemini = false
        showingGoogle = false
        geminiText = ""
    }

    func appendGemini(_ text: String) {
        geminiText += text
        statusMessage = nil
    }

    func copyPendingCrop() {
        guard let stagedUploadURL, let data = try? Data(contentsOf: stagedUploadURL) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
    }

    func copyPendingQuestion() {
        guard let pendingQuestion else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pendingQuestion, forType: .string)
        statusMessage = "Question copied. Paste it into the Lens page."
    }

    func discardStagedUpload() {
        if let stagedUploadURL { try? FileManager.default.removeItem(at: stagedUploadURL) }
        pendingUploadURL = nil
        stagedUploadURL = nil
        waitingForUploadClick = false
        pendingQuestion = nil
    }
}

struct WebResultsView: NSViewRepresentable {
    let host: WebHost
    func makeNSView(context: Context) -> WKWebView {
        host.webView.wantsLayer = true
        host.webView.layer?.cornerRadius = 14
        host.webView.layer?.cornerCurve = .continuous
        host.webView.layer?.masksToBounds = true
        host.webView.appearance = NSApp.effectiveAppearance
        return host.webView
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {
        nsView.appearance = NSApp.effectiveAppearance
    }
}
