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
