import AppKit
import SwiftUI
import KeyboardShortcuts

@MainActor
final class MenuBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let coordinator: AppCoordinator
    private var preferencesWindow: NSWindow?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        super.init()
        if let button = statusItem.button {
            let vectorURL = Bundle.main.url(forResource: "RegaliaMark", withExtension: "svg")
            let mark = vectorURL.flatMap(NSImage.init(contentsOf:))
            button.image = mark ?? NSApp.applicationIconImage.copy() as? NSImage
                ?? NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Regalia")
            button.image?.size = NSSize(width: 18, height: 18)
            button.image?.isTemplate = true
            button.toolTip = "Regalia"
        }
        let menu = NSMenu()
        let header = NSMenuItem(title: "Regalia", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(NSMenuItem(title: "Capture  Right Option ×2", action: #selector(capture), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Preferences…", action: #selector(showPreferences), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Web Setup…", action: #selector(showWebSetup), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Permissions…", action: #selector(permissions), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "About Regalia", action: #selector(about), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Regalia", action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        statusItem.menu = menu
    }

    @objc private func capture() { coordinator.hotkeyPressed() }
    @objc private func showWebSetup() { coordinator.showWebSetup() }
    @objc private func permissions() { PermissionManager.promptAndExplain() }
    @objc private func about() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Regalia",
            .credits: NSAttributedString(string: "Designed & developed by Ryan Ahmed")
        ])
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func showPreferences() {
        if preferencesWindow == nil {
            let root = TabView {
                Form {
                    Section("Invocation") {
                        InvocationShortcutPreferences { [weak coordinator] in coordinator?.updateHotkeyMode() }
                        KeyboardShortcuts.Recorder("Selection mode shortcut", name: .selectionMode)
                    }
                    Section("Selection") {
                        SelectionModePreference()
                    }
                }.formStyle(.grouped).tabItem { Text("General") }
                Form {
                    Section("Defaults") { DefaultRoutePreference() }
                    GeminiPreferences()
                }.formStyle(.grouped).tabItem { Text("Search") }
                Form {
                    Section("Panel placement") { PanelStylePreferences { [weak coordinator] in coordinator?.updatePanelStyle() } }
                    Section("Dismissal") { PanelInteractionPreferences { [weak coordinator] in coordinator?.updatePanelDismissBehavior() } }
                }.formStyle(.grouped).tabItem { Text("Panel") }
                Form {
                    Section("Google session") {
                        Button("Clear Regalia web data…") { WebDataManager.clear(completion: {}) }
                        Text("This clears only Regalia's WebKit data.").font(.caption).foregroundStyle(.secondary)
                    }
                }.formStyle(.grouped).tabItem { Text("Privacy") }
                AboutPreferences().tabItem { Text("About") }
            }
            let hosting = NSHostingView(rootView: root)
            hosting.frame = NSRect(x: 0, y: 0, width: 500, height: 620)
            let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Regalia Preferences"
            window.contentView = hosting
            preferencesWindow = window
        }
        preferencesWindow?.center()
        preferencesWindow?.makeKeyAndOrderFront(nil)
    }
}

private struct AboutPreferences: View {
    @State private var document: LegalDocument?
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0" }
    private var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1" }

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 68, height: 68)
            Text("Regalia").font(.system(size: 22, weight: .semibold, design: .rounded))
            Text("Version \(version) (\(build))").font(.caption).foregroundStyle(.secondary)
            Text("Designed & developed by Ryan Ahmed").foregroundStyle(.secondary)
            HStack {
                Button("Regalia License") { document = LegalDocument.load(name: "Regalia-License", title: "Regalia Software License") }
                Button("Open Source Notices") { document = LegalDocument.load(name: "ThirdPartyNotices", title: "Third-Party Notices") }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $document) { item in
            VStack(alignment: .leading, spacing: 10) {
                Text(item.title).font(.headline)
                ScrollView { Text(item.contents).font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                HStack { Spacer(); Button("Done") { document = nil }.keyboardShortcut(.defaultAction) }
            }.padding(18).frame(minWidth: 480, minHeight: 360)
        }
    }
}

private struct LegalDocument: Identifiable {
    let id = UUID()
    let title: String
    let contents: String
    static func load(name: String, title: String) -> LegalDocument {
        let contents = Bundle.main.url(forResource: name, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "Document unavailable."
        return LegalDocument(title: title, contents: contents)
    }
}

private struct SelectionModePreference: View {
    @AppStorage("defaultSelectionMode") private var modeRaw = "Both"
    var body: some View {
        Picker("Default selection mode", selection: $modeRaw) {
            Text("Text").tag("Text")
            Text("Visual").tag("Visual")
            Text("Both").tag("Both")
            Text("Last used").tag("Last used")
        }.pickerStyle(.segmented)
    }
}

private struct DefaultRoutePreference: View {
    @AppStorage("researchMode") private var route = "search"
    var body: some View {
        Picker("Default route", selection: $route) {
            Text("Search").tag("search")
            Text("Chat").tag("chat")
        }.pickerStyle(.segmented)
    }
}

private struct InvocationShortcutPreferences: View {
    @AppStorage("invocationStyle") private var style = "rightOption"
    let changed: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Invoke Regalia with", selection: $style) {
                Text("Double-tap Right Option").tag("rightOption")
                Text("Double-tap Right Command").tag("rightCommand")
                Text("Custom shortcut").tag("custom")
            }
            if style == "custom" {
                KeyboardShortcuts.Recorder("Record shortcut", name: .invoke) { _ in changed() }
                Text("Record a key combination, then use it from any app.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(style == "rightOption" ? "Default: tap Right Option twice quickly." : "Tap Right Command twice quickly.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.onChange(of: style) { _, _ in changed() }
    }
}

private struct PanelInteractionPreferences: View {
    @AppStorage("hideToEdge") private var hideToEdge = true
    let changed: () -> Void
    var body: some View {
        Toggle("Hide to edge on outside click", isOn: $hideToEdge)
            .onChange(of: hideToEdge) { _, _ in changed() }
    }
}

private struct PanelStylePreferences: View {
    @AppStorage("panelStyle") private var panelStyleRaw = PanelStyle.rightDrawer.rawValue
    let changed: () -> Void

    var body: some View {
        Picker("Panel placement", selection: $panelStyleRaw) {
            Text("Right drawer").tag(PanelStyle.rightDrawer.rawValue)
            Text("Left drawer").tag(PanelStyle.leftDrawer.rawValue)
            Text("Top dropdown").tag(PanelStyle.topDropdown.rawValue)
            Text("Bottom lift-up").tag(PanelStyle.bottomLiftUp.rawValue)
            Text("Floating card").tag(PanelStyle.floatingCard.rawValue)
        }.onChange(of: panelStyleRaw) { _, _ in changed() }
    }
}

private struct GeminiPreferences: View {
    @State private var key = ""
    @State private var hasSavedKey = false
    @State private var keyStatus = "No Gemini key saved"
    @State private var confirmClearWebData = false
    @AppStorage("geminiModel") private var model = "gemini-2.5-flash"
    @AppStorage("geminiGrounding") private var grounding = true
    @AppStorage("geminiConnectionActive") private var connectionActive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Gemini connection").font(.headline)
            HStack {
                SecureField("Paste Gemini API key", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveKey)
                Button("Save key", action: saveKey).disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack(spacing: 6) {
                Circle().fill(indicatorColor)
                    .frame(width: 7, height: 7)
                Text(keyStatus).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if hasSavedKey {
                    Button("Check") { checkConnection() }.buttonStyle(.link)
                    Button("Remove key", role: .destructive) {
                        _ = Keychain.delete("gemini")
                        hasSavedKey = false
                        connectionActive = false
                        keyStatus = "No Gemini key saved"
                    }.buttonStyle(.link)
                }
            }
            Text("Paste with ⌘V, then choose Save key. Regalia checks the Gemini connection and keeps the key in macOS Keychain.")
                .font(.caption2).foregroundStyle(.secondary)
            TextField("Model", text: $model).textFieldStyle(.roundedBorder)
                .onSubmit(checkConnection)
            Toggle("Use Google Search grounding", isOn: $grounding)
                .font(.caption)
            Text("Adds live web research and source links. Google provides a free quota; use beyond your project’s limits may be billed.")
                .font(.caption2).foregroundStyle(.secondary)
            Button("Clear Regalia web data…") { confirmClearWebData = true }
                .confirmationDialog("Clear Regalia’s saved Google session?", isPresented: $confirmClearWebData) {
                    Button("Clear Web Data", role: .destructive) {
                        WebDataManager.clear(completion: {})
                    }
                } message: {
                    Text("This removes cookies and site data from Regalia’s WebKit session only.")
                }
        }
        .onAppear {
            hasSavedKey = Keychain.read("gemini") != nil
            if hasSavedKey {
                keyStatus = "Saved · checking connection…"
                checkConnection()
            }
        }
    }

    private func saveKey() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if Keychain.save(value, for: "gemini") {
            key = ""
            hasSavedKey = true
            keyStatus = "Saved · checking connection…"
            checkConnection()
        } else {
            keyStatus = "Could not save key"
        }
    }

    private func checkConnection() {
        guard let savedKey = Keychain.read("gemini") else {
            hasSavedKey = false
            connectionActive = false
            keyStatus = "No Gemini key saved"
            return
        }
        connectionActive = false
        keyStatus = "Checking Gemini connection…"
        let selectedModel = model
        Task {
            let status = await GeminiProvider.checkConnection(key: savedKey, model: selectedModel)
            keyStatus = status
            connectionActive = (status == "Connected to Gemini")
        }
    }

    private var indicatorColor: Color {
        if keyStatus == "Connected to Gemini" { return .green }
        if keyStatus == "No Gemini key saved" { return .secondary }
        if keyStatus.hasPrefix("Checking") || keyStatus.hasPrefix("Saved") { return .orange }
        return .red
    }
}
