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
- **Governance:** these changes are on feature branch/PR #6. TenGate migration remains a separate Draft PR #3 and is not an activated constitution.
- **Source of rendering:** local embedded Three.js WebGPU/WebGL2, not Metal. The final product is a native App package, but the 3D engine is still browser-based; full Metal migration is a separate major engineering project.
