# iOS 26 + iPhone 13 Pro (A15) — Targeted rendering and touch integration

**Target:** iPhone 13 Pro running iOS 26.x. iPhone 13 Pro has A15 Bionic and a 6.1-inch ProMotion display, 2532 × 1170 physical pixels. The landscape UI is designed against roughly 844 × 390 **CSS points**, not 2532 × 1170 DOM pixels; it uses `viewport-fit=cover` plus safe-area inset CSS. Viewport geometry is not a reliable device identifier.

## Renderer selection
- iOS 26 WKWebView: **prefer original WebGPU/TSL, MRT, SSR, bloom, shadows, clustered lighting, full borough geometry** when `navigator.gpu.requestAdapter({powerPreference:'high-performance'})` returns a real adapter.
- iOS 15–25: existing WebGL2 path, unchanged minimum deployment target iOS 15.
- iOS 26 without WebGPU adapter: select WebGL2 (the full scene remains; advanced postprocessing still attempted).
- If WebGPU renderer initialization fails or silently falls back to WebGL under GPU depth settings: reload once with explicit WebGL2 to prevent reversed-depth black output. The session-scoped fallback flag or URL fragment prevents endless adapter retries.
- User-requested compatibility retry deliberately selects WebGL2 **and** direct full-scene rendering. It may bypass MRT/SSR/bloom while investigating errors; this is opt-in recovery, not the iOS 26 default or a claim of equal graphical effects.
- Three.js remains pinned at 0.187.0. iOS 26 compiles visible shaders on demand with normal scene culling before the first draw and waits for the first WebGPU submission before continuing the frame loop. The whole-city serial precompile and offscreen warm-up still serve the other platforms.

## Source changes
- `Apps/NYC-iOS/NYCWebView.swift`: WebGPU-capable iOS 26 bootstrap flag, DEBUG Web Inspector availability, preserved original HTML HUD.
- `Engine/Scene/js/main.js`: adapter probe; runtime backend checks; WebGPU lost-device and uncaptured-error diagnostics; explicit WebGL2 reload when GPU backend is unavailable; no changes to scene fidelity.
- `Apps/NYC-iOS/NYCGameBridge.swift`: if WebContent terminates or WebGPU fails or stalls before readiness on iOS 26, native code reloads the bundled file once with WebGL2 and attempts the usual post-processing pipeline. Failure details retain the first attempt's stage and cause. Manual compatibility retry selects WebGL2 with direct rendering. Both modes inject their flags before document scripts run.
- `Runtime/mobile.css`: additive safe-area layout for approximately 780–900 × <430 CSS-pixel landscape viewports; brand/radar/vehicle telemetry/modes remain visible.
- `.github/workflows/ios.yml` / `device-ipa.yml`: macOS 26 and Xcode 26 toolchain; optional iPhone 13 Pro simulator boot/screenshot; independent unsigned ARM64 IPA build.

## On-device validation gate (NOT yet passed)
1. Fully rebuild and pin `Assets/City/index.html`; an old IPA/checked-in HTML does not contain this branch's changes.
2. Deploy a properly developer-signed build to **physical iPhone 13 Pro running iOS 26**.
3. Confirm the renderer reports `ios26-webgpu-ready` or document which probe/backend fallback stage occurred. Safari 26 WebGPU support alone does **not** prove the WKWebView game scene renders.
4. Check actual city pixels and shader behavior at golden/midday/twilight/midnight lighting, rotating cameras, traffic, minimap, street signs, SSR/reflections and bloom.
5. Test original touch joystick and action buttons held simultaneously, drag-to-look, pinch-to-zoom, maps, four travel modes, safe-area clipping in both landscape orientations, and foreground/background.
6. Collect a WKWebView Web Inspector shader error or native copyable diagnostic if black screen remains. Check GPU device-lost and out-of-memory separately.
7. Record physical GPU frames and thermal behavior without implicitly reducing resolution, geometry, vehicles, shadows or effects. Simulator screenshots are NOT A15 device tests.

## Status
Code changes are on the `feat/ios26-iphone13pro-webgpu-20261121` feature branch. The original environment's GitHub Actions workflows previously failed before receiving runners and executing jobs. Do not claim an Xcode build or physical-device GPU pass without their respective evidence.

References:
- Apple Safari 26 release notes: https://developer.apple.com/documentation/safari-release-notes/safari-26-release-notes
- WebKit Safari 26 WebGPU: https://webkit.org/blog/17333/webkit-features-in-safari-26-0/
- Apple iPhone 13 Pro specs: https://support.apple.com/en-us/111871
