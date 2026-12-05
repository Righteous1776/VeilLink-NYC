# Current verified state — independent iOS/iPadOS NYC game

- **Product type:** independent native SwiftUI application, iOS/iPadOS minimum 15.0, built by XcodeGen from `project.yml`.
- **Original UI/UX default:** `Apps/NYC-iOS/NYCGameScreen.swift` now defaults to the bundled original HTML HUD and existing touch controls. The SwiftUI glass HUD is preserved but only appears when developer preference `NYCNativeHUDOptIn` is true. No original desktop HUD or control behaviors are replaced in the default IPA.
- **Map:** original Canvas2D live radar is restored for the landscape touch layout below the original branding; the original toolbar, mode bar, cameras, map and road-sign HUD are still accessible. No forced replacement UI in default IPA.
- **Camera:** original WebView swipe/pinch gesture input remains active; WKWebView's page pinch zoom is disabled to avoid conflict with the game's camera controls.
- **Game control contract:** `Engine/Scene/js/native-game-contract.js` validates native JSON commands, forwards controls to existing player/vehicle physics, and explicitly does not handle BLE/LAN/crypto.
- **Assets:** complete self-contained city bundle is pinned at `Assets/City/index.html` (5,456,536 bytes) alongside 5 borough polygons. No game-runtime CDN and no scene-fidelity reductions.
- **Prior verification:** source and native-HUD builds succeeded in earlier CI runs; original-HUD default is a new change requiring its own offline rebuild and simulator compile. Do not treat earlier results as validation of this change.
- **Original code:** SHA-1 verified with explicit reviewed changes to the user's historical original manifest, not an unreviewed copy or blanket bypass.
- **Not done:** real iOS 15 GPU and multitouch testing, signed/installed IPA, VeilLink authenticated transport, two-phone multiplayer, game economy, native Metal renderer.
- **Governance (2026-12-05):** Owner directive DIRECT_MAIN is active in `AGENTS.md`. Authorized agents implement directly in canonical `main` source. Earlier PR-only and INBOX_ONLY statements are historical, not mandatory gates. The historical TenGate draft PR #3 is not an activated constitution.
- **Source of rendering:** local embedded Three.js WebGPU/WebGL2, not Metal. The final product is a native App package, but the 3D engine is still browser-based; full Metal migration is a separate major engineering project.

## Real-device black-screen report (2026-11-14)

- **Observed by tester:** the earlier unsigned iOS IPA could finish loading and then show a pure black screen. CI compilation alone did not catch this; root cause remains unconfirmed until retested on hardware.
- **Remediation on PR #16:** the iOS WKWebView now selects WebGL2 consistently; WebGL2 disables unsupported reverse-depth assumptions; the engine samples the actual on-screen frame before clearing its loading overlay, falls back automatically to direct full-scene TSL rendering if MRT/SSR/bloom returns black, and keeps a visible error if direct rendering is also blank.
- **Runtime diagnostics:** WebKit navigation errors/process termination, GPU context loss, scene stage messages and JavaScript failures surface a native alert with a compatibility-mode retry and copyable stage/error detail.
- **Fidelity boundary:** scene geometry, five boroughs, vehicles, controls, materials and light presets remain intact. The direct-render recovery only bypasses the post-processing MRT/SSR/bloom chain when necessary; this is a temporary compatibility path, not a claim of identical post-FX visual quality.
- **Verification boundary:** Xcode simulator compilation and unsigned IPA builds verify packaging/compilation, not iPhone 3D output. The black-screen report cannot be marked resolved without a device displaying the city and a working camera/drive test.


## 2026-12-05 direct-main migration

- Main was fast-forwarded from `09e33f4196b58a999873f237249b6a076d075f59` to V7-RENDERING-II `fd6e6df3478c596ab654ad9759295ea3f722137c` (127 commits, 123 changed files). No history rewriting.
- DIRECT_MAIN governance committed at `df575d73e9650d77eb429d9db4d5059cb021888d`.
- Independent OMEGA helpers/tests, native journal/diagnostics and journal test harness, plus standalone renderer control fixtures recovered into canonical paths. OMEGA's full rendering graph is not yet reconciled with RENDERING-II.
- The initial audit found 35 non-main branches. After fast-forward, 21 had zero unique commits; 14 had divergent histories (not necessarily distinct missing code). Older offline/startup patches, legacy UI forks and divergent rendering work still require semantic reconciliation. See branch history rather than treating an Inbox patch as installed.
- No new full build, simulator or real-device result was verified by this migration. Preserve main's newer runtime, proof contract and original quality; do not blindly overwrite it with old snapshots.
