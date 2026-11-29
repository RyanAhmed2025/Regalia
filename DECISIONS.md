# Regalia implementation decisions

## 2026-11-29 · Golden Gate surfaces

Target the supplied macOS 27 Golden Gate design direction. Use system glass when available and a `NSVisualEffectView` fallback on supported older macOS releases. Result-reading surfaces remain solid. Accessibility appearance settings and Reduce Motion remain authoritative.

## 2026-11-29 · Research branches

A new invocation while a research panel is expanded creates a child of the active card; a new root session can be chosen when the panel is closed/hidden. Ordinary close promotes direct children to the closed card's parent. Close branch removes descendants. The initial implementation keeps legacy card fields as compatibility shims while new context items are wired.

## 2026-11-29 · Session isolation

Each Google research card owns its own `GoogleSession`/WKWebView. Switching visible cards reuses that card's session rather than navigating the previous card's view. Up to four idle views stay live (six when some sessions are busy); older idle views are parked with WebKit interaction state and URL, then recreated on activation. WebKit may not serialize page-internal state, so a parked Google page may reload when restored. Busy sessions are never parked.

## 2026-11-29 · Panel dismissal

Outside click hides the expanded panel to an edge peek when the preference is enabled. Hiding does not reset result sessions. Explicit close remains separate. Preference defaults to hide-to-edge.

## 2026-11-29 · Context and composer

Each captured text or image remains an ordered context item, separate from the authored draft. Selecting a chip opens its inspection popover; refinement updates that item in place and reuses its original frame when available. The composer wraps chips and a plain-text AppKit editor on one glass surface, sends on Return, and preserves Shift/Option-Return as newlines. Removing context never edits the draft.

## 2026-11-29 · Close and recovery

Closing a card or branch keeps its data and provider sessions for a 10-second Undo window. Session and frame cleanup occurs only when that window expires; evicted idle cards are cleaned immediately. A capture started for refinement uses the original display and selection rectangle when its source frame has expired.

## 2026-11-30 · Search provider boundary

Google image search submits the selected crop to Lens and confirms the resulting visual-results route. Follow-up queries use Lens's own visible query form. This depends on Google's changing web implementation and is not a documented Lens API; consent and anti-abuse checks remain user-controlled. See `SEARCH_ARCHITECTURE.md` for the current flow and limitations.
