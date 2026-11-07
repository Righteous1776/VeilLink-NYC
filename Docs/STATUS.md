# Current verified state — independent iOS/iPadOS NYC game

- **Product type:** independent native SwiftUI application, iOS/iPadOS minimum 15.0, built by XcodeGen from `project.yml`.
- **Native controls:** `Apps/NYC-iOS/NYCGameScreen.swift` now owns translucent touch HUD and mode menus. Steering-only left wheel; separate right gas/brake/boost/jump/altitude/horn. Buttons are native SwiftUI using SF Symbols and `.ultraThinMaterial`.
- **Map:** original Canvas2D `NYCMapSystem` live radar relocated top-left inside local WKWebView. Only original 3D renderer and dynamic minimap remain in the WebView; duplicate HTML buttons are hidden for the native IPA.
- **Camera:** other rendered world pixels remain the swipe/pinch gesture surface; native glass buttons occupy only their own hit areas.
- **Game control contract:** `Engine/Scene/js/native-game-contract.js` validates native JSON commands, forwards controls to existing player/vehicle physics, and explicitly does not handle BLE/LAN/crypto.
- **Assets:** complete self-contained city bundle is pinned at `Assets/City/index.html` (5,456,536 bytes) alongside 5 borough polygons. No game-runtime CDN and no scene-fidelity reductions.
- **Verification:** offline asset workflow https://github.com/Righteous1776/VeilLink-NYC/actions/runs/42396747015 — SUCCESS. iOS simulator workflow https://github.com/Righteous1776/VeilLink-NYC/actions/runs/42396753233 — SUCCESS. The latter compiled SwiftUI Game HUD on macOS.
- **Original code:** SHA-1 verified with explicit reviewed changes to the user's historical original manifest, not an unreviewed copy or blanket bypass.
- **Not done:** real iOS 15 GPU and multitouch testing, signed/installed IPA, VeilLink authenticated transport, two-phone multiplayer, game economy, native Metal renderer.
- **Governance:** these changes are on feature branch/PR #6. TenGate migration remains a separate Draft PR #3 and is not an activated constitution.
- **Source of rendering:** local embedded Three.js WebGPU/WebGL2, not Metal. The final product is a native App package, but the 3D engine is still browser-based; full Metal migration is a separate major engineering project.
