# Solve offline asset anxiety without artificially inflating IPA

## Diagnosis
The user's current iPhone screenshots show the native glass HUD on a white or black page with no city: real runtime failure. **The screenshots do not establish Internet downloads.** The existing IPA is small because HTML/JS/JSON compress well: 1,416,861 bytes ZIP versus 6,157,683 bytes expanded. The compiled renderer, procedural world and five borough boundaries are already in the IPA.

The original source *preview* `Engine/Scene/index.html` retains a jsDelivr importmap and Google Fonts links. The shipped `Assets/City/index.html` uses an esbuild bundle instead. Any local test of the raw source HTML can fetch the network; it is NOT the IPA resource.

## Proposed safeguards
1. **Native WebKit fail-closed blocker:** add `OfflineCityPolicy.swift`, which compiles `WKContentRuleList` blocking `http://`, `https://` and `ws://`/`wss://` requests. Call it in `NYCWebView.makeUIView` before calling `loadFileURL`. If compilation fails, show a local error and do not open game content.
2. **CSP in bundled HTML:** `connect-src 'none'` blocks JS fetch/XHR/WebSocket; scripts and styles are inline. Allow `file://`/same-origin and in-memory `data:`/`blob:` for local resources. Normal external GitHub anchor navigation stays blocked by the native delegate.
3. **Regression tests:** static checks for blocker installation, CSP and zero remote autoload tags, plus 5-borough local-data checks. A real iOS 15 airplane-mode/device network trace is still required to confirm no outbound requests and visible city.
4. **Asset provenance:** keep original 69 source files, bundled city SHA-256 and region file hashes; never invent gigabytes of 'photorealistic New York assets'. If a concrete model or texture is later found missing, obtain it with verified license/provenance, pin and bundle it explicitly, and verify installed IPA bytes.

## Explicit separation from black-screen root cause
This proposal **enforces no networking**; it does not pretend to fix unsupported iOS 15 WebGL2/TSL shaders or memory issues. Existing Draft PR #10 diagnoses renderer startup. Both need independent validation, and the shared edits to WebView/bundler must be conflict-resolved during Governor integration.

## Owner constraint
No IPA packaging, new build or signed artifact in this task; the patch is inert under `AGENT_INBOX` and must not self-apply.
