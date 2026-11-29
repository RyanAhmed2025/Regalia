import AppKit
import SwiftUI

@MainActor
final class SetupWindowController {
    private let window: NSWindow
    private let host = WebHost()
    private var verifying = false

    init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 680),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        let content = WebSetupContent(host: host, onVerify: { [weak self] in self?.verify() },
                                      onClose: { [weak self] in self?.window.orderOut(nil) })
        let hosting = NSHostingView(rootView: content)
        hosting.frame = window.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 850, height: 680)
        window.title = "Welcome to Regalia · Web Setup"
        window.contentView = hosting
        host.onInterruption = { [weak self] interruption in
            guard let self else { return }
            if let interruption {
                self.host.setStatus(interruption == .consent
                    ? "Google is asking for consent. Complete it here, then verify again."
                    : "Google needs a quick check. Complete it yourself, then verify again.")
            } else if self.verifying {
                UserDefaults.standard.set(Date(), forKey: "webSessionVerifiedAt")
                self.host.setStatus("Google loaded normally. This Regalia session has been verified.")
                self.verifying = false
            }
        }
    }

    func show() {
        if let url = URL(string: "https://www.google.com") { host.load(url) }
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    private func verify() {
        verifying = true
        host.setStatus("Checking the Google session…")
        if let url = URL(string: "https://www.google.com/search?q=regalia") { host.load(url) }
    }
}

private struct WebSetupContent: View {
    @ObservedObject var host: WebHost
    let onVerify: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Welcome to Regalia").font(.system(size: 22, weight: .semibold, design: .rounded))
                Text("This is Regalia’s own Google browser session, separate from Safari and Chrome. If Google asks, accept cookies or complete any check yourself. Regalia never clicks or fills Google pages for you.")
                    .font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            WebResultsView(host: host)
            HStack {
                Text(host.statusMessage ?? "by Ryan Ahmed").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Verify Google") { onVerify() }
                Button("Done") { onClose() }
            }
        }.padding(18)
    }
}
