# Regalia
<div align="center">
  <img src="assets/Regalia.png" alt="Regalia Logo" width="150" height="150" />
  <p> R E G A L I A </p>
</div>



**Circle to Search for Mac.** Select anything on screen and search it without leaving the app you are using.

Regalia is a native macOS utility designed and developed by **Ryan Ahmed**. It brings Pixel's “Circle to Search” interaction to the Mac: invoke a shortcut, select a screen region, and get visual or text results in a compact research panel.

> Regalia is an independent project and is not affiliated with Google or Apple.

## What it does

- Captures a still frame only when you invoke Regalia; select and refine a region with a native overlay.
- Recognizes text locally with Apple Vision and creates visual crops in memory.
- Sends image selections directly to Google Lens and text selections to Google Search when you submit.
- Keeps results in a persistent WebKit panel so you can refine a Lens search or continue research.
- Supports ordered context cards, follow-up prompts, and an optional Gemini chat route.
- Stores an optional Gemini API key in macOS Keychain.

## How search works

Regalia separates local selection from remote search. The complete image and text routes, confirmation checks, recovery behavior, and known Google compatibility limits are described in [Search architecture](docs/SEARCH_ARCHITECTURE.md). The short version:

1. Regalia captures the screen and builds the selected crop locally.
2. When you commit a visual search, Regalia encodes the crop as JPEG in memory and submits it to Lens through a multipart upload in the app's persistent WebKit session.
3. Regalia checks the resulting Google URL before showing the search as successful. Follow-up queries are entered into Lens's own result form so the image session remains attached.
4. Text search opens a Google results URL for the selected or typed query. Gemini is a separate, optional route.

Google controls its pages and may change them, require a consent choice, or present an anti-abuse challenge. Regalia does not import browser cookies or bypass those screens. See [privacy and limitations](docs/SEARCH_ARCHITECTURE.md#privacy-and-provider-boundaries).

## Install

Download the latest `Regalia.dmg` from the repository's Releases page, open it, and drag **Regalia.app** to **Applications**. Check the published SHA-256 file before opening the image.

Unsigned builds cannot be notarized without an Apple Developer ID. On first launch, macOS may block the app: Control-click Regalia in Applications, choose **Open**, then confirm. This is Apple's standard first-launch override for an unsigned app; it does not make the build notarized. Screen Recording and, for the default double-Right-Option gesture, Input Monitoring may also need to be enabled in System Settings. A Developer ID-signed and notarized release is the lowest-friction distribution path.

The project includes a DMG packager with a drag-to-Applications window and SHA-256 generation. See [release packaging](CONTRIBUTING.md#release-builds).

## Build from source

Requirements: macOS 14 or later, Xcode, Homebrew, and XcodeGen.

```sh
brew install xcodegen
make verify
make run
```

`make verify` generates the Xcode project, builds the Debug app, and runs the test suite. Live Google checks are opt-in; see [Contributing](CONTRIBUTING.md#checks).

## Use Regalia

- Regalia stays in the menu bar. The default invocation is a quick double-tap of **Right Option**. You can record a standard shortcut in Preferences.
- Drag to select a region; move or resize the selection, then press **Return** or choose **Search**.
- In visual mode, Enter submits the selected image to Lens. To add the selected area as context and wait while you type a prompt, use **Control + Option + Enter**.
- Type a query in the compact composer and press Enter to send it using the active mode. Search and Chat keep their own routes.
- Select a context chip to inspect/refine it; use the remove action to drop it.
- Escape closes the selection overlay; the panel can be dismissed separately.

## Permissions and privacy

Screen capture, crop generation, and OCR run locally. A committed Google search sends the selected crop or text query to Google; a Gemini request sends the context and prompt to Google's Gemini service. Regalia uses its own persistent WebKit data store, not Safari or Chrome cookies. The optional Gemini key is kept in Keychain and is not displayed after saving. Google may set data in Regalia's WebKit session according to its own site behavior.

The app needs Screen Recording permission to capture the display. The default double-Right-Option listener may need Input Monitoring; a recorded shortcut is an alternative. Permissions are managed in **System Settings → Privacy & Security**.

## Project notes

- [Developer vision](docs/VISION.md)
- [Problems solved](docs/PROBLEMS_SOLVED.md)
- [Search architecture](docs/SEARCH_ARCHITECTURE.md)
- [Full recreation and Windows porting guide](Regalia.exe.txt)
- [Known limitations](BLOCKERS.md)
- [License](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md)

## Status

Regalia is under active development. The automated tests cover core selection, routing, and state behavior, but Google can change Lens/Search pages independently. A successful build is not a substitute for a release-machine walkthrough of screen permissions, selection, and live Google behavior. Current verification and remaining manual checks are tracked in [the acceptance log](docs/ACCEPTANCE_LOG.md).
