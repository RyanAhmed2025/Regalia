# Problems Regalia addresses

Regalia is built around the gap between seeing something useful on a Mac screen and getting a focused answer about it.

| Problem | Regalia's approach |
| --- | --- |
| Searching a visual item requires saving or manually uploading a screenshot | Select a region over a frozen screen frame and submit its in-memory crop directly to Lens. |
| A search surface can appear ready without having received the image | Confirm the returned Lens route before reporting visual results; expose retry or user-action states when the route is not confirmed. |
| A follow-up can discard the image and become an unrelated text search | Submit follow-up text through Lens's own visible query form in the persistent WebKit session. |
| OCR text and user-authored query are easy to conflate | Keep selected content as context and the typed prompt as a separate editable draft. |
| Search interrupts the app and loses the source region | Keep results in a compact panel and retain the frame/context for refinement. |
| Overlay interactions can leak to the window underneath | Make the selection overlay and panel own their interaction state, with explicit selection and composer hit areas. |
| Context can be hard to inspect or remove independently | Present ordered context items as individual chips with inspect/refine/remove actions. |
| API key management can prompt for account authentication or expose the credential in the UI | Store the optional Gemini key in Keychain and keep the saved value hidden from the settings UI. |

These are design goals and implementation choices, not a claim that every display, Google account, country, or macOS build behaves identically. See [known limitations](../BLOCKERS.md) and [search architecture](SEARCH_ARCHITECTURE.md) for the boundaries.
