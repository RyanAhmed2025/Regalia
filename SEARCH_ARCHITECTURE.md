# Search architecture

Regalia's search route starts with an explicit user selection. Capture, OCR, and crop creation happen locally; provider requests begin only when the user commits a search or chat action.

## Visual search with Google Lens

1. `SelectionOverlayView` returns the selected geometry over a retained screen frame.
2. `AppCoordinator` builds the corresponding crop from that frame. `LensImage` encodes an in-memory JPEG, caps its longest edge at 1600 pixels, and flattens transparency onto white. It does not stage the crop on disk or put it on the clipboard.
3. `GoogleSession` keeps one `WKWebView` backed by `WKWebsiteDataStore.default()`. It loads a Lens origin page, then submits the image as a multipart form to `https://lens.google.com/v3/upload` using the `encoded_image` field.
4. The navigation delegate classifies the resulting URL. A visual result route is required before Regalia records the search as successful; consent and challenge pages become user-action states, and an unexpected page is an error rather than a false success.
5. If a prompt accompanies the crop, or the user follows up later, Regalia waits for Google's visible `q` form field, sets its value, emits the input event, and submits that form. This keeps the Lens image session attached to the follow-up.

JPEG encoding runs away from the main thread. Search requests are generation-token guarded so late navigation callbacks cannot overwrite a newer selection or route. Google pages are fitted for the narrow results pane, with app-owned UI replacing excess browser chrome.

## Text search

Text mode uses OCR from Apple's Vision framework and/or the user's typed query. Regalia builds an encoded `https://www.google.com/search?q=…` URL, preserving literal plus signs such as `C++`. A text result only completes when the returned URL contains the requested query. OCR does not silently become an editable prompt: selection/context and the user's draft remain distinct.

## Modes and context

- A committed visual selection goes to Lens, with an optional typed prompt as a Lens refinement.
- Control + Option + Enter adds the selected area as context and leaves the composer ready for a query instead of immediately submitting it.
- Text selections route to Google Search; Chat routes to the configured Gemini provider.
- Context items are stored in order and rendered as individual chips. The query field is not used as a hidden container for selected content.

The route decision is centralized in `SearchRoute`; provider navigation and page confirmation live in `GoogleSession`/`GooglePage`. This separation keeps selection intent testable without pretending that Google's page implementation is a stable API.

## Why the earlier flow regressed

The earlier visible Lens landing page only said the crop was ready and asked the user to upload it. That displayed the destination, but did not perform the core Circle-to-Search action. A successful-looking URL alone was also insufficient proof that Lens received the image. The current flow performs the upload from the committed crop and classifies the destination before marking the request as visual results. It also keeps Lens follow-ups in the existing page session instead of replacing them with a generic text search URL.

This is still browser automation against Google's changing web interface, not a documented Lens API. Google can change form fields, redirects, URL markers, layout, consent, or abuse checks. The app reports those cases and offers retry/manual completion; it does not bypass account, consent, CAPTCHA, or anti-abuse controls. Live compatibility needs to be checked on the release build and supported region.

## Privacy and provider boundaries

- Screen capture, crop generation, and OCR run on the Mac.
- A visual search sends the selected crop to Google Lens. Text search sends its query to Google Search.
- Gemini is optional and separate; its request includes the chosen context and user's prompt.
- Regalia uses its own persistent WebKit site-data store. It does not read or import Safari/Chrome cookies.
- Google may retain submitted content and apply its own account, region, consent, and service policies. Review Google's policies before using sensitive material.
- A private API integration, if added later, should be a separate provider with its own explicit configuration and data disclosure.
