# Contributing

Thanks for helping improve Regalia. The project is a native macOS app built with Swift, AppKit, SwiftUI, ScreenCaptureKit, Vision, and WebKit. Xcode project settings are generated from `project.yml` with XcodeGen.

## Development setup

Requirements: macOS 14 or later, Xcode, Homebrew, and XcodeGen.

```sh
brew install xcodegen
make verify
make run
```

Useful targets: `make gen`, `make build`, `make test`, `make verify`, and `make audit`.

## Checks

Run the focused unit tests and build checks for code changes. The live Google test is opt-in and sends its synthetic fixture to Google:

```sh
REGALIA_LIVE_GOOGLE=1 xcodebuild -project Regalia.xcodeproj -scheme Regalia \
  -destination 'platform=macOS' test
```

Do not run it with private screenshots, personal documents, or real user content. Live results can vary with network, region, account state, and Google page changes. Never claim a live provider check passed unless it was run and observed.

For UI changes, manually check the selection overlay, keyboard focus, context chips, panel scrolling, and the compact WebKit results pane. For capture changes, include Retina and multi-display behavior when hardware is available.

## Change guidelines

- Keep capture, OCR, and crop creation local until the user submits a provider action.
- Keep provider routes explicit and report unexpected destinations as failures, not successful searches.
- Do not import cookies from another browser or bypass provider consent, CAPTCHA, or anti-abuse checks.
- Never commit API keys, user screenshots, OCR text, or query logs.
- Update architecture/limitations documentation when provider behavior or data flow changes.
- Add tests for deterministic routing/state logic; keep real-provider checks opt-in.

## Pull requests

Explain the user problem, the behavior changed, and how it was verified. Include screenshots only when they contain no private screen content. Call out any manual check that could not be performed.

## Release builds

`Scripts/package.sh` creates `build/release/Regalia.dmg`, a drag-to-Applications installer window, and a SHA-256 sidecar. A notarized release requires a Developer ID identity, team ID, and `notarytool` profile:

```sh
REGALIA_TEAM_ID=… \
REGALIA_DEVELOPER_IDENTITY='Developer ID Application: …' \
REGALIA_NOTARY_PROFILE=… \
make package
```

Without those credentials, create an ad-hoc-signed, **not notarized** local install image with:

```sh
REGALIA_UNSIGNED=1 make package
```

Unsigned distribution has a first-launch Gatekeeper override and may require users to grant Screen Recording/Input Monitoring permission again after app replacement. Do not describe it as notarized or frictionless. Publish the `.dmg` and matching `.sha256` together in a GitHub Release.
