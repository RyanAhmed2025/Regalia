# Regalia
## Product vision, technical architecture, feasibility study, and implementation plan

**Document type:** Product and engineering specification  
**Project:** Regalia  
**Platform:** macOS  
**Primary interaction:** Global hotkey → frozen-screen selection → live visual/text search → persistent conversational side panel  
**Proposed implementation:** Swift, AppKit, ScreenCaptureKit, Vision, and WKWebView  
**Status:** Architecture proposal / pre-implementation  
**Last reviewed:** 29 November 2026

---

## 1. Executive summary

Regalia is a lightweight macOS utility inspired by the immediacy of Google's Circle to Search on Pixel devices. It should let a user invoke a global shortcut from anywhere in macOS, select text or a visual region directly on a frozen copy of the screen, and receive search results in a compact, persistent panel without opening or managing a conventional browser window.

The central interaction is deliberately simple:

1. Press a global hotkey.
2. Regalia captures the chosen display and presents a frozen-screen selection surface.
3. The pointer becomes a selection tool. A click-and-drag creates a selection.
4. Regalia interprets the selection as text, an image/visual region, or a mixed query.
5. Results appear in a movable side panel or floating card.
6. The user can refine the selection, add a typed question, or continue the conversation in Google's AI Mode interface.
7. Escape closes the active Regalia session and restores the desktop.

The product should feel immediate even when the remote search is not. Local capture, selection, OCR, crop generation, and panel animation must be optimized independently from Google's network and inference time.

**Important feasibility boundary:** a native macOS application can control capture, selection, OCR, cropping, window management, and the presentation of a web experience. It cannot guarantee Google's internal Lens upload flow, AI Mode availability, authentication behavior, response latency, or freedom from CAPTCHA/anti-abuse checks. Google's public OAuth policy explicitly blocks OAuth authorization inside embedded webviews, including WKWebView. A persistent WKWebsiteDataStore preserves website data for ordinary web sessions, but it does not override that policy. Regalia must therefore treat Google web integration as a compatibility-tested external dependency, not a stable private API.

---

## 2. Product vision

### 2.1 The intended feeling

Regalia should feel like a system capability rather than a small browser:

- **Immediate:** the hotkey should respond without a visible launch delay.
- **Direct:** the user selects what they see, not a file they must save and upload.
- **Continuous:** the selection can be adjusted repeatedly without dismissing the tool.
- **Contextual:** text, diagrams, products, UI elements, and photographs should all be selectable.
- **Conversational:** the user can ask follow-up questions about the selected material.
- **Quiet:** no Dock clutter, browser tabs, address bar, or unrelated browser chrome.
- **Native:** macOS window behavior, keyboard handling, animation, accessibility, and display scaling should feel coherent.
- **Lightweight:** no persistent high-frame-rate capture loop when the tool is idle; no unnecessary background services or bundled browser engine beyond WebKit.

### 2.2 Core user story

> From any application, I press my chosen shortcut, drag around the text or visual content I care about, and Regalia immediately searches it. If the result is not quite right, I resize or move the selection, select a different region, or type an additional question. The results remain in a compact panel, where I can continue the conversation. Escape dismisses the entire experience.

### 2.3 Functional requirements

| ID | Requirement | Priority |
|---|---|---|
| R-01 | Global hotkey invokes Regalia from another foreground application | P0 |
| R-02 | Capture the selected display and show a frozen visual overlay | P0 |
| R-03 | Click-and-drag creates a rectangular selection | P0 |
| R-04 | Selection supports move, resize, and redraw | P0 |
| R-05 | Crop is generated locally from the frozen image | P0 |
| R-06 | Text within the selected region can be recognized using Apple Vision | P0 |
| R-07 | Search can use recognized text, selected image, or both | P0 |
| R-08 | A floating panel displays results without a normal browser window | P0 |
| R-09 | User can type a question and continue a conversation | P0 |
| R-10 | Escape closes the overlay and panel | P0 |
| R-11 | Panel supports multiple presentation/entry animations | P1 |
| R-12 | User can choose the display to capture on multi-monitor systems | P1 |
| R-13 | Text can be selected, copied, and searched independently of image upload | P1 |
| R-14 | User can switch between Google web experience and an API-backed native experience | P2 |
| R-15 | Preferences include shortcut, panel placement, privacy, and search mode | P1 |
| R-16 | Global hotkey can invoke a new capture while a result panel or prior research session is already open | P0 |
| R-17 | Multiple research sessions can be stacked, revisited, and dismissed independently | P0 |
| R-18 | A new selection can optionally inherit context from the active/parent research card | P1 |
| R-19 | Local history can retain copied text, selected crops, and query metadata according to user privacy settings | P1 |

---

## 3. Interaction design

### 3.1 Invocation and capture

A global shortcut (initial proposal: **Option + Space**) invokes Regalia. The shortcut must be configurable because it may conflict with macOS, Spotlight, third-party utilities, or the active application.

On invocation:

1. Confirm that required Screen Recording permission is available.
2. Identify the target display. Default to the display containing the pointer, with a user preference for the main display.
3. Capture a single frame using ScreenCaptureKit's screenshot facilities.
4. Present the overlay using a borderless, high-level AppKit window.
5. Transfer keyboard focus to the overlay so Escape and selection controls work immediately.

Do not assume capture will always complete in less than 20 ms. Capture time varies with display resolution, refresh rate, GPU load, macOS version, display topology, and permission state. The engineering target should be measured on supported hardware rather than advertised as a guaranteed platform constant.

### 3.2 Selection model

The selection surface should support the following gestures:

- **Click and drag on empty space:** create a new rectangle.
- **Drag inside the rectangle:** move the current selection.
- **Drag any of eight handles:** resize from the corresponding edge or corner.
- **Click outside the rectangle:** begin a new selection.
- **Escape:** close Regalia.
- **Return / configurable action:** submit or refresh the current selection.
- **Command-C:** copy selected OCR text when a text selection is active.

Selection behavior must not depend on maintaining an awkward hand pose or repeated clicks. Mouse, trackpad, and keyboard interaction are the primary macOS inputs.

### 3.3 Text selection versus visual selection

Regalia should distinguish two complementary modes:

**Text mode**
- Run Vision OCR on the frozen display image.
- Map recognized text observations into overlay coordinates.
- Allow users to click a detected line or drag across text blocks.
- Extract text locally and send the text query when appropriate.
- Preserve OCR confidence and bounding boxes so the UI can indicate uncertain recognition.
- Allow copying recognized text without contacting Google.

**Visual mode**
- Crop the selected rectangle from the captured image.
- Prepare a suitable image representation and submit it through a supported search path.
- Retain the crop locally during the active session so the user can refine it without recapturing the desktop.

**Hybrid mode**
- Send both OCR text and the crop when the selected content benefits from both forms of context.
- Let the user add a typed instruction, for example: “Identify this product” or “Explain the highlighted diagram.”

The user should not have to choose a mode before every selection. Regalia can infer a likely mode from OCR coverage and selection geometry, while exposing a simple override.

### 3.4 Live refinement

The selection UI should feel continuous, but remote requests should be controlled.

Recommended behavior:

- Update the selection outline at display refresh rate while dragging.
- Do not upload on every mouse-move event.
- On mouse-up, generate a new crop and schedule a search.
- If the user continues editing before the previous request completes, cancel or supersede the stale request where possible.
- Use request identifiers so late responses from an older crop cannot overwrite results for a newer selection.
- Optionally provide a short debounce window (for example, 150–250 ms) after mouse-up to avoid sending multiple requests during rapid refinement.
- Display the new crop immediately in the panel while the new remote result is loading.
- Keep the previous result visible until the next result is ready, clearly marked as belonging to the previous selection if necessary.

This gives the user the perception of live refinement without wasting bandwidth or creating a request storm.

### 3.5 Results panel and five presentation styles

The results surface should be an AppKit `NSPanel` (or a carefully managed borderless `NSWindow`) whose content is either a WKWebView or a native chat view.

Five presentation styles are proposed:

1. **Right-side drawer:** enters from beyond the right edge and occupies approximately 28–35% of the display.
2. **Left-side drawer:** enters from beyond the left edge.
3. **Top drop-down:** descends from the top edge.
4. **Bottom lift-up:** rises from the bottom edge, similar to a compact assistant sheet.
5. **Floating movable card:** appears near the selection or screen center and can be dragged to another location.

The panel should remain above the frozen overlay, but should not permanently steal input from the selection surface. The app must define clear focus rules: selection interaction when the overlay is active; text entry and conversation interaction when the panel is active.

The five styles are presentation variants of one panel system, not five independent windows or implementations.

### 3.6 Re-entrant hotkey and nested research cards

**This is a defining Regalia capability, not a minor convenience.** The global hotkey must remain active while Regalia is already showing results. Invoking it again must start another capture/selection operation without closing, replacing, or corrupting the current research session.

The intended workflow is cumulative:

1. The user selects a paragraph and receives a result in Card 1.
2. While Card 1 remains visible, the user presses the Regalia hotkey again.
3. Regalia captures the current desktop state (including the visible result panel if the user chooses to select from it) and opens a fresh selection layer.
4. The user selects a phrase, image, citation, or result from the previous research.
5. The new query appears as Card 2, linked to Card 1 when appropriate.
6. The user can continue invoking the hotkey to create Card 3, Card 4, and deeper research branches.

This makes Regalia a lightweight visual research workspace: the user can investigate a result, select a claim or source inside that result, and immediately investigate that next layer without manually copying text, switching tabs, or losing the previous context.

#### Session and card model

Do not model Regalia as one global screenshot, one selection rectangle, and one result panel. Model it as a **session coordinator** managing multiple independent research sessions.

Each session/card should have:
- a unique session ID;
- parent session ID (optional);
- creation timestamp and sequence number;
- captured image reference and selected crop (subject to retention settings);
- OCR text and selected text, if any;
- user-entered prompt;
- provider and request status;
- result view / conversation state;
- parent-child relationship and navigation state.

A card may be a search result, a follow-up conversation, or a child investigation derived from another card. The card stack should preserve the relationship between the original selection and subsequent investigations.

#### Recommended interaction behavior

- **Hotkey while idle:** start a new capture and selection session.
- **Hotkey while a result panel is open:** create a new child or sibling research card and start a new capture/selection flow; do not dismiss the current card.
- **Hotkey while a selection overlay is already active:** configurable behavior—either ignore the duplicate invocation, cancel and restart the active selection, or open a new nested selection. The recommended default is to ignore repeated key events until the current selection surface is resolved, preventing accidental overlay multiplication.
- **Escape:** close the active selection layer first. If no selection layer is active, close the currently focused card. A configurable “close all” shortcut or repeated Escape may dismiss the entire Regalia workspace.
- **Card navigation:** users can switch between cards, return to a parent, reopen previous cards, and close individual cards.
- **Context inheritance:** a child card can optionally include its parent's selected text, crop summary, or user prompt as context. It must not silently upload the entire parent screenshot or full conversation history.
- **Visual selection of prior results:** allow the user to select text or an image from a visible Regalia result card, subject to the capture mode and window-capture limitations. The product should also offer a direct “Investigate this” action on selected result text as a faster and more reliable alternative to recapturing the panel.

#### Card-stack presentation

The results workspace should support a compact stack metaphor:
- active card is foregrounded;
- prior cards remain represented as smaller, offset cards or a collapsible card rail;
- a card counter or breadcrumb indicates the current depth (for example, `Research 2 of 4`);
- parent/child navigation is explicit;
- cards can be rearranged or pinned later, but MVP should prioritize predictable navigation over elaborate spatial behavior.

The five panel entrance animations remain presentation choices for the workspace. They should not determine session identity or destroy the card stack. A new card can animate into the same panel region while older cards remain accessible.

#### Important distinction: session history versus clipboard history

Regalia should maintain two related but distinct concepts:

1. **Research history:** cards, parent-child links, prompts, provider state, and conversation results.
2. **Captured-object history:** selected text snippets, OCR text, crops, and copied objects that the user explicitly chooses to retain.

Do not silently turn every screenshot or OCR result into permanent history. By default, session assets should be temporary and cleared when the session closes; users may opt into local history or pin individual cards/snippets. A “copy” action should place the chosen text/object on the system clipboard and may optionally add it to a user-controlled Regalia collection.

#### Concurrency and resource management

Multiple cards must not imply multiple uncontrolled capture loops or unbounded WebViews.

- Only one selection overlay should normally be active at a time.
- Each search request belongs to a session ID and generation ID.
- A late response may update its own card but must never overwrite the active card's result.
- Keep one reusable WKWebView only if its navigation and history semantics can safely support the card model. Otherwise use one web view per active web conversation with a strict memory limit, or open a selected card in a dedicated panel view.
- Native API conversations should retain per-card conversation IDs and histories.
- Captured images should be reference-counted or session-owned and released when no card/history setting requires them.
- Provide a maximum active-card policy and graceful cleanup for old inactive sessions.
- Never recapture or upload a previous card's full-screen image merely because a new card was opened.

This feature makes the session coordinator and card model foundational architecture. It should be designed before provider integration, even if the first MVP displays only a simple card list rather than a sophisticated stacked animation.

### 3.7 Dismissal and restoration

Escape should close the panel and overlay as one session. Dismissal should:

- stop pending UI work;
- invalidate outstanding request IDs;
- release large image buffers when no longer needed;
- restore the user's prior application focus as reliably as AppKit permits;
- avoid leaving an invisible high-level window or event monitor behind.

A second hotkey press may optionally cancel the active session. This behavior should be configurable and tested.

---

## 4. Recommended technical architecture

### 4.1 Technology choices

| Layer | Recommendation | Reason |
|---|---|---|
| Language | Swift | Native macOS APIs, concurrency, memory safety |
| Application shell | AppKit | Precise control of windows, panels, events, and focus |
| Capture | ScreenCaptureKit | Current Apple framework for display/window capture and screenshot workflows |
| OCR | Vision (`VNRecognizeTextRequest`) | On-device text recognition; fast and accurate recognition modes |
| Selection surface | Custom `NSView` | Low-overhead drawing, hit-testing, mouse tracking, and keyboard handling |
| Results web surface | WKWebView | Uses the system WebKit engine; avoids bundling Chromium |
| Website persistence | `WKWebsiteDataStore.default()` | Persistent website cookies and cache for ordinary web content |
| Global shortcut | Carbon `RegisterEventHotKey` or a maintained HotKey package | Reliable global shortcut registration in a resident macOS app |
| Image processing | Core Graphics / Core Image / ImageIO | Crop, scale, encode, and downsample images locally |
| Concurrency | Swift Concurrency + dedicated utility tasks | Keep OCR, encoding, and network work off the main thread |
| Preferences | UserDefaults initially | Small settings footprint; migrate only if necessary |

**Why AppKit first:** the core product is an interactive desktop overlay. AppKit provides direct control over `NSWindow`, `NSPanel`, `NSView`, event handling, and window levels. SwiftUI can be used for preferences or selected panel content, but should not be forced into the latency-sensitive selection layer.

### 4.2 Capture architecture

Use ScreenCaptureKit as the preferred capture implementation. Apple's current framework provides display/window content discovery, filters, stream configuration, and screenshot capture APIs. It also requires explicit Screen Recording permission and an appropriate usage description.

Preferred flow:

1. Request shareable content and identify the intended `SCDisplay`.
2. Create an `SCContentFilter` for that display.
3. Configure screenshot output dimensions and image format.
4. Capture a single frame using `SCScreenshotManager` where supported by the deployment target.
5. Convert the returned image into a retained `CGImage`/pixel buffer for overlay drawing, OCR, and crop generation.

A continuously running `SCStream` is not necessary for the first version. A single screenshot is more power-efficient and simpler to reason about. A stream may be considered later only if a feature genuinely requires live updates.

`CGWindowListCreateImage` appears in older examples, but should not be the foundation of a new implementation. Prefer the current ScreenCaptureKit screenshot APIs and verify availability against the minimum macOS deployment target.

### 4.3 Frozen overlay architecture

Create a borderless `NSWindow` covering the target display. The window coordinator should permit one active selection overlay while existing research cards remain alive in the results workspace. Its content view draws:

- the captured image;
- a dimming mask outside the selection;
- the selection border and resize handles;
- OCR text overlays when enabled;
- lightweight loading or selection hints.

The captured screenshot is static for the session. The overlay must not continuously recapture the desktop.

Use the correct coordinate conversion between:
- AppKit points;
- display coordinates;
- screenshot pixel dimensions;
- Vision's normalized bounding-box coordinates (origin convention differs from AppKit).

Retina scaling, display rotation, mixed-DPI monitors, and non-zero screen origins must be explicitly handled. A crop that is correct on a single 1x display may be wrong on a Retina or multi-display setup if coordinate conversion is assumed rather than tested.

### 4.4 OCR architecture

Run `VNRecognizeTextRequest` against the captured image or a downscaled working copy. The request supports fast and accurate recognition levels, language configuration, and language correction.

Recommended sequence:

1. Capture screenshot.
2. Display overlay immediately.
3. Start OCR asynchronously.
4. Draw the selection UI without waiting for OCR.
5. Add OCR bounding boxes when recognition completes.
6. If the user has already made a visual selection, crop and search immediately; OCR can enrich the request in parallel.
7. If the user selects a recognized text block, use its text as the primary query.

Do not claim a universal OCR completion time such as 40 ms. Performance depends on image dimensions, language, text density, hardware, and recognition settings. Benchmark both `.fast` and `.accurate` on representative screenshots.

### 4.5 Search orchestration layer

Keep the search provider separate from the overlay and panel. Define a small internal interface conceptually equivalent to:

- `SearchInput`: crop image, OCR text, typed prompt, and session identifier.
- `SearchProvider`: submits a query and returns a result destination or structured response.
- `SearchSession`: tracks the current selection, request generation, conversation state, unique session ID, and optional parent session ID.
- `ResearchWorkspace`: owns the card stack, active card, parent-child links, and per-card navigation state.
- `CapturedObject`: represents a user-selected text snippet or crop that may be copied, pinned, or attached to a child investigation.

This abstraction prevents the selection UI from depending directly on Google's changing website structure.

The initial implementation can have a **Google Web Provider**. A later build may add a **Gemini API Provider** or another supported provider. Do not mix undocumented upload mechanics into the `SelectionOverlayView`.

### 4.6 Results panel and WKWebView

WKWebView is attractive because it uses the system WebKit engine and avoids bundling a separate browser runtime. Configure a persistent website data store if the product intentionally retains the user's web session.

However:

- persistent cookies do not guarantee that a website will permit every embedded sign-in flow;
- Google explicitly blocks OAuth authorization in embedded webviews, including WKWebView;
- spoofing a Chrome user-agent does not convert WebKit into Chrome and should not be used as an authentication workaround;
- web pages may open new windows, redirect, change markup, or behave differently in an embedded view;
- a web view may consume substantially more memory and CPU than the native overlay itself.

Use a standard, honest WebKit user agent. If a Google sign-in flow is required, open the supported authentication flow in the system browser or another Google-compliant authentication surface, then return to Regalia only through a supported mechanism. Do not attempt to extract browser cookies or bypass Google's embedded-browser restrictions.

### 4.7 Global shortcut and menu-bar behavior

Regalia should run as a menu-bar utility, not as a permanently visible Dock application, if the user chooses that mode.

Implementation considerations:

- Use `LSUIElement` / the appropriate agent-app configuration for a menu-bar-only experience.
- Register a global shortcut using Carbon `RegisterEventHotKey` or a maintained package such as HotKey.
- Make the shortcut configurable.
- Detect registration failure and explain conflicts in Preferences.
- Do not use a broad, always-on keyboard event tap unless necessary; it can introduce accessibility permissions and security friction.
- Keep the process resident but idle. No screen capture or OCR should run until invocation.

A menu-bar item should provide a fallback way to invoke Regalia, open Preferences, inspect permissions, and quit.

---

## 5. Google integration: feasibility and risk

### 5.1 The critical distinction: public web UI versus private upload endpoint

The supplied prototype suggests sending a multipart POST containing `encoded_image` to `https://google.com` and expecting a Lens or AI Mode result page. This is not a dependable implementation contract.

A generic POST to the Google homepage is not a documented Lens API. The actual Lens web flow may rely on internal endpoints, session state, request tokens, changing form fields, redirects, client-side code, and anti-abuse checks. These details can change without notice.

**Do not build Regalia's core around a guessed endpoint, a hard-coded `vsrid`, or a reverse-engineered upload request.** It may work temporarily and then fail without warning. It may also trigger CAPTCHA, rate limiting, bot checks, or account challenges.

### 5.2 Google Lens and AI Mode are separate product surfaces

Lens-style visual search and AI Mode conversational search may have different entry points, capabilities, account requirements, regional availability, and web behavior. A successful image-search submission does not guarantee that the result opens in AI Mode or that a continuous AI conversation can be resumed from that exact image context.

The implementation should test the actual user journey on supported accounts and regions before committing to the Google web UI as the only provider.

### 5.3 Integration options

#### Option A — Embed Google's public web experience in WKWebView

**Advantages**
- Closest to the requested Google interface.
- Search and follow-up UI are provided by Google.
- No need to build a chat interface from scratch.
- WebKit is already part of macOS.

**Disadvantages**
- Google may restrict sign-in or functionality inside embedded webviews.
- Direct image upload may not be supported through a stable public endpoint.
- Web UI and DOM changes can break assumptions.
- CAPTCHA, rate limits, account checks, or regional availability can interrupt the flow.
- The web UI may be slower and heavier than a purpose-built native panel.

**Recommendation:** prototype this route early, but only through supported navigation and user-visible web interactions. Treat it as a compatibility experiment, not a guaranteed API.

#### Option B — Use a supported Gemini API for native chat

**Advantages**
- Native SwiftUI/AppKit chat interface.
- Direct image and text input through a documented API.
- Streaming responses can create a responsive experience.
- No embedded Google web login requirement for API requests.
- UI and conversation state remain under Regalia's control.

**Disadvantages**
- Requires API key/project setup and billing/usage review.
- API responses are not identical to Google's consumer AI Mode.
- Search grounding and available tools depend on current API capabilities, model support, account configuration, and regional availability.
- Regalia must implement chat history, citations, loading states, errors, and conversation UX.

**Recommendation:** the best engineering fallback for a reliable native experience, but do not describe it as “Google AI Mode.” It is an API-backed Gemini experience.

#### Option C — Open the user's normal browser

**Advantages**
- Uses the browser's established Google session.
- Avoids embedding restrictions associated with WKWebView.
- More likely to behave like the regular Google website.

**Disadvantages**
- Breaks the no-browser-clutter vision.
- Context handoff and return-to-app behavior may be awkward.
- Browser automation is fragile and should not be the default product architecture.

**Recommendation:** use only as an explicit fallback for sign-in or unsupported web flows, not as the normal results experience.

### 5.4 Recommended provider strategy

Build the product around a provider abstraction:

- **Primary prototype:** test whether the Google Lens/AI Mode web journey works in WKWebView without unsupported endpoint assumptions.
- **Reliable native fallback:** a Gemini API-backed panel with image + text input and streaming responses.
- **Authentication fallback:** launch a compliant system-browser authentication flow only when necessary.
- **Failure state:** if a Google web flow is blocked, show a clear explanation and offer the native API provider or browser handoff.

This prevents a third-party website change from disabling the entire desktop selection tool.

---

## 6. Performance strategy: what “zero-lag” can realistically mean

Regalia should target **instant local feedback**, not promise instant remote answers.

### 6.1 Separate the latency budget

| Stage | Target behavior | Control |
|---|---|---|
| Hotkey recognition | Immediate perceived response | Mostly local |
| Screenshot capture | As fast as supported hardware/API allows | Local, variable |
| Overlay presentation | No waiting for OCR or network | Local |
| Selection drawing | Smooth at display refresh rate | Local |
| Crop generation | Fast, in-memory | Local |
| OCR | Asynchronous; never blocks overlay | Local |
| Request submission | Immediate after selection settles | Network-dependent |
| First remote result | Show loading state and stream where supported | Provider/network-dependent |
| Follow-up conversation | Keep panel alive; avoid full session restart | Provider-dependent |

The exact values must be established through profiling. Do not promise “under 20 ms capture,” “40 ms OCR,” or “under one second to first token” without repeatable benchmark evidence on named hardware and network conditions.

### 6.2 Practical optimizations

- Keep Regalia resident in a low-activity state.
- Avoid launching a new process for every hotkey.
- Capture one frame, not a continuous stream.
- Present the overlay before OCR finishes.
- Reuse the frozen screenshot and crop from memory.
- Downsample only when the provider's input requirements permit it; preserve enough resolution for small text.
- Encode images off the main thread.
- Prefer JPEG or HEIC where acceptable for payload size; use PNG where crisp text/line art requires it.
- Avoid repeated re-encoding of identical crops.
- Debounce mouse-up submissions.
- Cancel or ignore stale search requests.
- Keep WebKit alive across selection changes where possible, rather than rebuilding the web view.
- Animate the panel with Core Animation/AppKit transitions without delaying input.
- Instrument capture, OCR, crop, encode, request, and first-result times separately.

### 6.3 Memory and energy

A Retina screenshot can be large. Retaining multiple full-resolution screenshots, crops, and encoded copies can increase memory quickly.

Use a single session-owned image buffer where practical. Release it on dismissal. Avoid persistent frame capture. Profile WebKit memory separately from the native shell; the web content may dominate the app's footprint.

---

## 7. Permission, account setup, and first-run experience

First-run setup should resolve predictable blockers before the user depends on the hotkey.

### 7.1 Screen Recording permission

Regalia needs Screen Recording permission to capture desktop content. Include a clear `NSScreenCaptureUsageDescription` in the app's configuration and provide a guided setup screen.

Expected setup:
1. Explain why screen capture is required.
2. Direct the user to System Settings → Privacy & Security → Screen & System Audio Recording (wording can vary by macOS version).
3. Ask the user to enable Regalia.
4. Explain that the app may need to be restarted after permission is granted.
5. Run a test capture and confirm success.

Do not silently fail or display a blank overlay when permission is missing.

### 7.2 Accessibility and input permissions

A Carbon global hotkey generally avoids the need for a broad keyboard event tap. If later features require Accessibility APIs, synthetic input, or event monitoring, request only the relevant permission and explain the purpose. Do not request Accessibility access merely because the app has a global shortcut.

### 7.3 Google account and web session

If using WKWebView:
- test ordinary Google browsing separately from Google OAuth sign-in;
- do not assume that the user's Safari or Chrome login is shared with WKWebView;
- explain that WKWebView has its own website data store;
- allow a user to open a compliant sign-in flow in the system browser if needed;
- do not promise that signing in once in Safari will automatically authenticate the embedded view;
- provide a way to clear Regalia's website data.

The app should not request or store the user's Google password. It should not copy browser cookies or attempt to defeat Google's embedded-webview policy.

### 7.4 Network, bot checks, and regional availability

First-run diagnostics should test:
- network reachability;
- whether the selected Google page loads;
- whether image search is available for the account/region;
- whether a CAPTCHA or account challenge is shown;
- whether follow-up conversation works;
- whether the flow survives a new Regalia session.

A CAPTCHA or bot check must be treated as a provider-side interruption. Regalia should not attempt to solve, evade, or automate around it. Show the page or a clear fallback and let the user complete any required action themselves.

### 7.5 First-run checklist

- [ ] macOS version is supported.
- [ ] Screen Recording permission is granted.
- [ ] Capture test succeeds on the intended display.
- [ ] Global shortcut registers successfully.
- [ ] Shortcut conflict is reported clearly.
- [ ] Google web page can be opened in the chosen presentation mode.
- [ ] Google sign-in behavior is understood and tested.
- [ ] Lens/image-search path is tested without undocumented assumptions.
- [ ] AI Mode availability is checked for the user's account and region.
- [ ] CAPTCHA and network failure states are visible and recoverable.
- [ ] Native API fallback is configured if selected.
- [ ] User understands which content leaves the Mac.

---

## 8. Privacy and security

Regalia can capture highly sensitive content: messages, financial records, work documents, passwords, private photos, and account pages. Privacy must be a first-class product requirement.

### 8.1 Data handling rules

- Capture only after explicit hotkey invocation.
- Do not record or upload the full screen by default.
- Upload only the selected crop and/or OCR text required for the active query.
- Make the destination provider clear before sending content.
- Do not store screenshots after the session unless the user explicitly enables history.
- Do not log raw OCR text, screenshots, image payloads, cookies, or prompts in diagnostic logs.
- Provide a “local-only / copy text” path where possible.
- Provide a clear session reset and website-data clearing option.
- Never collect Google credentials directly.
- Use HTTPS and documented provider APIs for API-backed modes.
- Keep API keys out of source control and avoid embedding a personal developer key in a distributed application.

### 8.2 User control

Preferences should include:
- default search provider;
- whether OCR runs automatically;
- whether images are uploaded automatically after selection;
- confirmation before sending sensitive-looking selections (optional);
- website data clearing;
- session history on/off;
- shortcut and panel placement.

A visible indicator should make it clear when a selection is being sent to a remote provider.

---

## 9. Known engineering hurdles and mitigations

| Hurdle | Why it matters | Mitigation |
|---|---|---|
| Screen Recording permission | Capture may fail until granted; OS behavior varies | Guided permission flow and capture diagnostic |
| ScreenCaptureKit API availability | APIs and configuration vary by macOS version | Set a clear minimum macOS target; availability-check newer APIs |
| Multi-monitor coordinates | Screens may have negative origins, different scales, and rotations | Central coordinate-conversion layer; test each display independently |
| Retina scaling | AppKit points differ from screenshot pixels | Store pixel dimensions and scale metadata; convert explicitly |
| Overlay window levels | Panel may appear behind overlay or steal focus | Central window coordinator and tested level ordering |
| Keyboard focus | Escape or typing may go to the wrong window | Explicit focus-state machine |
| Global shortcut conflicts | OS or other apps may own the shortcut | Configurable shortcut and registration feedback |
| OCR delay | Dense/high-resolution screenshots take longer | Asynchronous Vision requests; show overlay first |
| OCR false positives | Text selection may be inaccurate | Confidence-aware overlays and manual crop fallback |
| Crop orientation and coordinates | Incorrect mapping sends the wrong region | Unit tests for coordinate conversion and crop boundaries |
| Image payload size | Large crops increase upload time | Smart resize/compression with quality thresholds |
| Google web changes | DOM and upload flows may change | Avoid undocumented endpoint dependence; isolate provider |
| OAuth blocked in WKWebView | Google blocks embedded OAuth authorization | Use compliant system-browser flow; never spoof user agent |
| Cookie isolation | Browser login may not be available in WKWebView | Explain separate web session; do not copy cookies |
| CAPTCHA / bot checks | Provider may challenge automated-looking traffic | Stop automation, show challenge, offer manual fallback |
| Rate limiting | Repeated crop submissions can trigger limits | Debounce, cancel stale requests, respect provider limits |
| AI Mode availability | Account, region, rollout, and product changes may differ | Test account/region; fallback provider |
| Web content opens new windows | WKWebView does not behave exactly like a full browser | Implement navigation/UI delegates and explicit external-link policy |
| WebKit memory usage | Web content may dominate a lightweight app | Reuse one web view, measure memory, provide native fallback |
| App sandbox / signing | Distribution and permissions may complicate capture | Validate entitlements, signing, notarization, and permission behavior early |
| API key distribution | Embedded secrets can be extracted from an app | User-supplied key, secure server proxy, or approved auth architecture |
| Privacy concerns | Screen contents can be sensitive | Crop-only transmission, clear consent, no raw-content logging |

---

## 10. Architecture flow

```text
Global Hotkey
     |
     v
Regalia App Coordinator
     |
     +---- Permission / Display Check
     |
     v
ScreenCaptureKit: Capture One Frame
     |
     +------------------------------+
     |                              |
     v                              v
Frozen Overlay                  Background Vision OCR
(AppKit NSWindow/NSView)        (VNRecognizeTextRequest)
     |                              |
     +---------------+--------------+
                     |
                     v
             Selection Controller
       (create / move / resize / text)
                     |
                     v
              Query Composer
       (crop + OCR text + typed prompt)
                     |
                     v
             Search Provider Layer
                /          \
               /            \
              v              v
      Google Web Provider   Gemini API Provider
       (WKWebView)          (native chat UI)
              \              /
               \            /
                     v
               Results Panel
         (NSPanel + presentation modes)
                     |
                     v
          Refine / Follow-up / Escape
```

---

## 11. Development roadmap

### Phase 0 — Technical spike: prove the risky assumptions

**Goal:** answer the biggest feasibility questions before building a polished interface.

Tasks:
- Create a minimal AppKit menu-bar application.
- Register a global shortcut.
- Capture one display using ScreenCaptureKit.
- Display the frozen frame in a borderless overlay.
- Verify permission flow and restart behavior.
- Load the ordinary Google web experience in WKWebView.
- Test account sign-in behavior honestly, without user-agent spoofing.
- Investigate whether a supported image-to-Lens workflow exists for the intended user journey.
- Test AI Mode follow-up continuity and region/account constraints.

**Exit criteria:** capture and overlay work reliably; Google web feasibility is documented; unsupported upload assumptions are either replaced or explicitly rejected.

### Phase 1 — Native selection engine

**Goal:** deliver a polished, provider-independent selection experience.

Tasks:
- Implement drag-to-create selection.
- Implement move and eight resize handles.
- Implement coordinate conversion for Retina and multiple displays.
- Implement dimming mask and selection styling.
- Implement Escape and session dismissal.
- Add keyboard and trackpad usability.
- Add crop generation and local preview.

**Exit criteria:** selection and crop are correct and smooth on supported display configurations; invoking the hotkey from an open result card creates a separate session without losing the previous card.

### Phase 2 — OCR and local intelligence

**Goal:** make text selection feel like a native system feature.

Tasks:
- Integrate Vision OCR.
- Draw recognized text bounding boxes.
- Support click-to-select text blocks and drag-across text.
- Support copy-to-clipboard.
- Add fast/accurate recognition settings and language configuration.
- Combine OCR with visual crop when useful.

**Exit criteria:** text can be selected and copied without any network request; visual selection still works when OCR fails.

### Phase 3 — Results panel and provider integration

**Goal:** show results in the five presentation styles and keep conversation alive.

Tasks:
- Build the reusable `NSPanel` results surface.
- Add right, left, top, bottom, and floating-card presentations.
- Implement one persistent WKWebView instance where practical.
- Add provider abstraction and request lifecycle.
- Prototype the supported Google web route.
- Add native Gemini API fallback if selected.
- Implement stale-request suppression and loading/error states.
- Add typed follow-up input and conversation continuity.

**Exit criteria:** the panel remains stable while selections change; the selected provider's supported flow works end-to-end.

### Phase 4 — Performance, reliability, and privacy

**Goal:** make the app suitable for daily use.

Tasks:
- Profile capture, overlay, OCR, crop, encoding, and provider latency independently.
- Test low-memory and high-resolution display conditions.
- Add cancellation and cleanup.
- Add privacy settings and clear session data.
- Add provider diagnostics and CAPTCHA/manual fallback.
- Test sleep/wake, display changes, app switching, and shortcut conflicts.
- Test VoiceOver/keyboard access where feasible.

**Exit criteria:** no stale results, no persistent capture while idle, predictable permission errors, and measured performance on target Macs.

### Phase 5 — Packaging and distribution

**Goal:** ship a signed, understandable macOS application.

Tasks:
- Configure menu-bar-only behavior.
- Add app icon, preferences, onboarding, and diagnostics.
- Sign and notarize the app if distributing outside a local development build.
- Verify Screen Recording permission behavior in the packaged build.
- Document minimum macOS version and supported hardware.
- Provide an uninstall and website-data reset path.

**Exit criteria:** clean install, first-run permission setup, successful capture, and reliable update/launch behavior.

---

## 12. Suggested project structure

```text
Regalia/
├── App/
│   ├── RegaliaApp.swift
│   ├── AppDelegate.swift
│   ├── AppCoordinator.swift
│   └── MenuBarController.swift
├── Capture/
│   ├── ScreenCaptureService.swift
│   ├── DisplayProvider.swift
│   └── CaptureImage.swift
├── Overlay/
│   ├── OverlayWindowController.swift
│   ├── SelectionOverlayView.swift
│   ├── SelectionController.swift
│   ├── SelectionGeometry.swift
│   └── CoordinateMapper.swift
├── OCR/
│   ├── TextRecognitionService.swift
│   └── RecognizedTextRegion.swift
├── Workspace/
│   ├── ResearchWorkspace.swift
│   ├── ResearchCard.swift
│   ├── ResearchHistoryStore.swift
│   └── CapturedObject.swift
├── Search/
│   ├── SearchProvider.swift
│   ├── SearchRequest.swift
│   ├── SearchSession.swift
│   ├── GoogleWebProvider.swift
│   └── GeminiAPIProvider.swift
├── Panel/
│   ├── ResultsPanelController.swift
│   ├── PanelPresentationStyle.swift
│   ├── WebResultsView.swift
│   └── NativeChatView.swift
├── Preferences/
│   ├── PreferencesView.swift
│   └── PreferencesStore.swift
├── Support/
│   ├── PermissionManager.swift
│   ├── HotKeyManager.swift
│   ├── ImageEncoder.swift
│   └── Diagnostics.swift
└── Resources/
    ├── Assets.xcassets
    └── Info.plist
```

Keep the first prototype smaller if desired, but avoid placing capture, OCR, selection, Google requests, card history, and window lifecycle into one giant `AppDelegate`. The supplied single-file starter is useful as a sketch, not as the long-term architecture.

---

## 13. Corrections to the supplied starter prototype

The original prototype communicates the idea well, but several implementation claims and code paths should not be carried forward unchanged.

1. **Capture API:** use ScreenCaptureKit as the preferred modern capture layer. Avoid making deprecated or legacy screenshot calls the foundation of a new app.
2. **Capture latency:** `<20 ms` is not guaranteed. Measure on actual target Macs.
3. **OCR latency:** `~40 ms` is not guaranteed. OCR must be asynchronous and benchmarked.
4. **Google upload:** posting multipart data to `https://google.com` is not a documented Lens upload contract. It will not reliably return a Lens/AI Mode session.
5. **User-agent spoofing:** pretending WKWebView is Chrome does not make it Chrome and does not solve embedded OAuth restrictions. Use an honest user agent.
6. **Google authentication:** Google's published policy blocks OAuth in embedded webviews, including WKWebView. A persistent data store does not override this.
7. **Cookie assumptions:** WKWebView's persistent store is persistent for that web view's data store; it does not mean it inherits Safari or Chrome's signed-in session.
8. **Image crop correctness:** `NSImage.lockFocus()` is not a sufficient coordinate strategy for all Retina and multi-display cases. Crop from a known pixel-backed image using explicit pixel coordinates.
9. **Selection handles:** the starter code only supports moving or drawing a rectangle. Eight-handle hit-testing, cursor changes, minimum dimensions, clamping, and resize anchoring still need implementation.
10. **Mouse interaction:** do not submit a remote search on every drag event. Submit after a selection settles, and ignore stale responses.
11. **Panel focus:** a non-activating panel and a key overlay need deliberate focus management. The initial sample does not fully solve this.
12. **Window ordering:** the overlay and panel levels must be tested together. A panel at `.floating` is not automatically guaranteed to layer correctly in every window configuration.
13. **Multi-display support:** `NSScreen.main` alone is not a complete display-selection strategy.
14. **Error handling:** capture, permission, encoding, network, provider, and authentication failures need explicit states.
15. **Single-file structure:** split the implementation into services and controllers once the proof of concept works.

---

## 14. Performance acceptance criteria

These are proposed engineering acceptance criteria, not claims about current performance. Establish a reference Mac and record actual results before tightening targets.

| Area | Acceptance criterion |
|---|---|
| Hotkey | Invocation is reliable from common foreground applications |
| Overlay | Appears as soon as capture is ready; does not wait for OCR or remote search |
| Selection | Pointer tracking and outline remain smooth during drag |
| Crop | Pixel-accurate on Retina and non-Retina displays |
| OCR | Runs off the main thread; never blocks selection |
| Search | Only the matching session's latest settled selection can update that session's card; other cards remain isolated |
| Panel | All five presentation styles open/close without visible layout jumps |
| Memory | Session buffers released on dismissal; no continuous capture while idle |
| Network | Provider failures do not crash or close the selection tool |
| Privacy | Only selected content is transmitted, with clear user control |

For benchmarking, log timestamps for:
- hotkey received;
- capture requested;
- capture completed;
- overlay visible;
- OCR started/completed;
- selection completed;
- crop ready;
- request submitted;
- first response byte / first rendered result;
- panel animation completed.

Never log the screenshot, crop, recognized text, user prompt, credentials, or cookies in ordinary diagnostics.

---

## 15. Open decisions before implementation

The following decisions should be resolved during the technical spike, not guessed in advance:

1. **Minimum macOS version:** choose based on the ScreenCaptureKit APIs and deployment targets required.
2. **Default display:** display under the pointer or primary display?
3. **Default panel style:** right drawer or floating card?
4. **Default provider:** Google web UI, Gemini API, or provider choice at first launch?
5. **Image submission route:** is there a supported, stable Google Lens path for this exact desktop workflow?
6. **AI Mode continuity:** can the selected Google web journey maintain the required conversation in WKWebView?
7. **Authentication:** is a system-browser sign-in handoff acceptable when required?
8. **Search trigger:** submit immediately on mouse-up, or show a small explicit search affordance?
9. **History:** should sessions disappear on Escape, or may the user opt into local history?
10. **Distribution:** personal/local build, direct distribution, or Mac App Store? Distribution choice affects sandboxing, signing, permissions, and review constraints.

---

## 16. Recommended MVP scope

Do not attempt to perfect Google integration, OCR text selection, five animations, and all display configurations in the first build.

The most efficient MVP is:

1. Menu-bar resident AppKit application.
2. Configurable global shortcut.
3. ScreenCaptureKit single-frame capture.
4. Full-screen frozen overlay.
5. Drag-to-select, move, and eight-handle resize.
6. Pixel-correct local crop.
7. Vision OCR in the background.
8. One right-side results panel.
9. One tested provider path, with a clear fallback.
10. Re-entrant hotkey and a basic research-card stack with parent/child links.
11. Escape dismissal and privacy-conscious cleanup.

After this works reliably, add the other panel animations, text-block selection, native chat, and additional provider options.

---

## 17. Final recommendation

**Build Regalia as a native AppKit application with a provider-independent selection engine and a first-class multi-session research workspace.** Use ScreenCaptureKit for capture, Vision for OCR, a custom `NSView` for selection, and a reusable `NSPanel` for the results surface. Use WKWebView only as a replaceable Google web presentation layer, not as the core of the product.

The most important architectural decisions are to separate the fast local interaction from the slower remote search, and to separate each research card's state from the currently active selection. The hotkey must be re-entrant: a user should be able to launch a fresh investigation while earlier results remain open, creating a navigable chain of research rather than replacing the current result. The frozen screen, selection rectangle, handles, crop preview, OCR, and panel transitions should all remain responsive regardless of whether Google is loading, asking for authentication, presenting a CAPTCHA, or temporarily unavailable.

For the exact consumer Google AI Mode experience, the main risk is not Swift or macOS. It is the absence of a guaranteed, documented desktop image-upload-to-AI-Mode handoff and the restrictions that apply to embedded Google authentication. Resolve this in Phase 0. Do not spend weeks polishing the overlay only to discover that the assumed Lens upload route is unstable.

If the Google web route proves compatible, Regalia can present it in a clean WKWebView panel. If it does not, the native selection experience can still succeed with a supported API-backed assistant, while a browser handoff remains an explicit fallback.

**Regalia's defining feature is not a particular Google endpoint. It is the immediate transition from anything visible on the Mac to a refined, contextual, conversational search—without making the user leave their workflow. Its second defining feature is continuity: every result can become the starting point for another investigation, with stacked cards and user-controlled history preserving the trail.**

---

## 18. Technical references

The following primary documentation supports the platform and integration constraints. Google Lens web internals are intentionally not treated as a documented API.

1. Apple — ScreenCaptureKit overview:  
   https://developer.apple.com/documentation/ScreenCaptureKit

2. Apple — Capturing screen content in macOS:  
   https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos

3. Apple — `SCScreenshotConfiguration`:  
   https://developer.apple.com/documentation/screencapturekit/scscreenshotconfiguration

4. Apple — `SCContentFilter`:  
   https://developer.apple.com/documentation/screencapturekit/sccontentfilter

5. Apple — Vision `VNRecognizeTextRequest`:  
   https://developer.apple.com/documentation/vision/vnrecognizetextrequest

6. Apple — Recognizing text in images:  
   https://developer.apple.com/documentation/vision/recognizing-text-in-images

7. Apple — `WKWebsiteDataStore`:  
   https://developer.apple.com/documentation/webkit/wkwebsitedatastore

8. Apple — `WKWebViewConfiguration.websiteDataStore`:  
   https://developer.apple.com/documentation/webkit/wkwebviewconfiguration/websitedatastore

9. Google Developers Blog — Upcoming security changes to Google's OAuth 2.0 authorization endpoint in embedded webviews (29 June 2021; explicitly includes WKWebView on macOS):  
   https://developers.googleblog.com/upcoming-security-changes-to-googles-oauth-20-authorization-endpoint-in-embedded-webviews/

10. Google for Developers — WebView behavior notes, including Google Sign-In limitations:  
    https://developers.google.com/admob/ios/browser/webview/click-behavior

---

**Document conclusion:** Regalia is technically feasible as a native macOS capture-and-selection utility. The native interaction layer is the controllable part and should be built first. Google Lens/AI Mode integration is the principal external dependency and must be validated through a focused technical spike before it becomes a product assumption.
