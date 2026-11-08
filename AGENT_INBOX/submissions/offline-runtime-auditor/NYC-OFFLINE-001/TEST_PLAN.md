# Validation plan (future authorized integration only)

**Already checked in this turn:** exact old IPA ZIP inventory and static markup/network strings; two source files on current main fetched by blob SHA; no runtime device network trace. This is forensic file inspection, not compilation.

**Not run:** Node tests on proposed code, Xcode/iOS15 build, airplane-mode runtime, dual B/C learning gates, Inbox machine gate; no IPA packaging.

1. Verify current `main` full SHA and read existing PR #10 before integration; shared files `NYCWebView.swift` and `Scripts/build-offline.mjs` require a reviewed rebase after PR #10.
2. Machine-gate this exact six-file Inbox drop after approved A/B/C installation; until then `LEARNING_BLOCKED`.
3. Authorized Governor applies source PATCH.diff to separate integration branch; `git apply --check`, code review, original SHA/provenance audit.
4. Run `node --test Tests/offline-network-policy.test.mjs` (must test CSP emitted after bundling), original 113 scene tests and pinned assets hash checks. Check zero implicit remote CSS/JS/media references.
5. Compile macOS iOS 15 simulator and confirm WKContentRuleList compiles in WebKit; deliberately test `fetch('https://...')`, stylesheet/image URL and WebSocket rejection while `file://City/index.html` and local canvas shaders remain functional.
6. Confirm no `WKURLSchemeHandler`/hidden XHR bypass, no WebView error page requiring network and no accidental remote audio/video asset loading.
7. Only after a separately authorized new device build, test with **Airplane Mode enabled before first launch**, no retained online cache and actual iOS15 WebGL2 rendering. Capture network requests/logs and user-visible status. If scene still absent, diagnose shader/renderer independently (PR #10).
8. Do not package or distribute any IPA under this Inbox task.

Acceptance requires real on-device no-network behavior. A green static checker alone is insufficient.

## Additional offline-vs-shader evidence to collect
- Repeated extraction of both actual IPA HTML payloads found no syntactic global `fetch(`, no `new XMLHttpRequest` or `new WebSocket`; a `texelFetch(` shader function is **not** a network fetch. Check the post-bundle binary rather than raw preview source.
- Add an allowed-request ledger at runtime: `file:`, `data:` and `blob:` only; fail tests on HTTP/HTTPS/WS requests. Use native WKWebView request instrumentation and WebKit network inspection on real iOS 15 hardware; static scans cannot prove zero runtime traffic.
- Record timing checkpoints from first WKWebView file load to `renderer.init()`, geometry build, `await precompileShaders()`, `renderer.setAnimationLoop` and native `nyc.ready`. A prolonged shader phase does not indicate download.
- Count materials and compile jobs on device, log first failing shader compile (no silent exception suppression), inspect WebGL2 extension support and GPU memory. Treat this as investigation of PR #10 rather than modifying this offline-policy patch.
- Preserve original world geometry/shader fidelity; never claim shader caches compiled on another GPU can simply be downloaded and reused across iOS 15 devices.

## Newly verified 69-file audit cross-check
- Owner-supplied `纽约城市_检查包.zip`: ZIP CRC integrity passed; its own SHA256SUMS checksums validated for all five in-archive referenced evidence/report files.
- Checked all **69/69** CSV paths against original nested `slop-newyork-main.zip`, verifying both sizes and SHA-256, with **zero missing/extra entries**.
- Compare original import-map `mrdoob/three.js@dev` with current app's `three@0.187.0` by **verified source commit/release and actual shader/node API behavior**. Neither a local syntax test nor an apparent JS module match proves full rendering compatibility.
- Treat `online_dependency_manifest.json` as a *static source-load inventory*, not a runtime network capture. Check bundled HTML's actual autoload tags and WKWebView network events separately.
- No extra artwork/model/texture data has been delivered in the 15.4 KB audit ZIP; do not claim its ingestion materially expands IPA content.
- Remain **INBOX_ONLY**: this addendum is evidence, not an applied patch or permission to run packaging.
