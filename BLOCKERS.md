# Known limitations and release checks

This file records constraints that affect real-world use. It is not a list of claims that the app has been tested on every supported configuration.

## Provider dependency

Google Lens/Search are rendered in WebKit and their upload form, result URLs, page layout, account requirements, and anti-abuse behavior can change without notice. Regalia confirms expected result routes and reports consent/challenge/failure states, but cannot guarantee service availability, region behavior, or CAPTCHA-free operation. Live Google behavior should be checked before each release with a synthetic, non-sensitive image.

## Signing and permissions

- No Developer ID identity is configured in this checkout. The unsigned packaging path creates an ad-hoc-signed DMG, but it is not notarized. First launch may require Control-click → Open, and app replacement can reset Screen Recording trust.
- Screen Recording is needed for capture. The default double-Right-Option gesture may need Input Monitoring; a recorded shortcut is the alternative.
- A signed and notarized release requires a Developer ID team, signing identity, and stored notarytool profile.

## Manual release walkthrough

Before publishing a release, check on a clean Mac account where practical:

- first launch, permissions, and uninstall/reinstall behavior;
- selection, resize handles, OCR, and multi-display/Retina scaling;
- visual image-only Lens search, follow-up refinement, text search, consent/challenge recovery;
- panel focus, context chips, prompt submission, scrolling, dismissal, and Reduce Motion;
- packaged DMG opens, the Applications drop target is visible, and the published SHA-256 verifies.

The latest automated verification should be recorded in [the acceptance log](docs/ACCEPTANCE_LOG.md). Interactive checks requiring a real display, provider account, or installer should remain explicitly marked manual until observed.
