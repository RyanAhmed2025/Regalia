# Security

Regalia captures screen content only when invoked. Capture, crop generation, and OCR are local. Submitted visual searches go to Google Lens; text queries go to Google Search; Gemini requests go to Google's Gemini service when that optional route is selected. The app does not import cookies from other browsers. Gemini credentials are stored in macOS Keychain.

Please do not file public issues containing screenshots, credentials, personal search content, or details that could put someone else's data at risk.

For a suspected vulnerability, use GitHub's **Report a vulnerability** action on the repository if private vulnerability reporting is enabled. If it is unavailable, contact the maintainer privately through the GitHub account that owns the repository. Do not include real user screen content in a report unless it is essential and has been sanitized.

The project is under active development; security fixes are assessed against the latest main branch and most recent release.
