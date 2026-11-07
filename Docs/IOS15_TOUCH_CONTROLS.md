# iOS 15+ native compatibility and touch controls

## Platform
- **Minimum iOS/iPadOS: 15.0** (`project.yml`, Swift Package).
- Native shell is SwiftUI + WKWebView, landscape left/right, local `City/index.html` bundled into IPA. `.statusBarHidden(true)` replaces iOS 16+ persistent overlays API.
- iOS 15/16 inject `__NYC_FORCE_WEBGL2__ = true` before executing the bundled JS. `WebGPURenderer` uses its built-in WebGL 2 backend; iOS 17+ prefers WebGPU only when `navigator.gpu` is actually available, otherwise WebGL 2.
- Build target includes Safari 15 syntax lowering (`esbuild target safari15`), but browser API differences still need a real-device run.
- The iOS 15 fallback **does not delete buildings, lower texture resolution, or shrink map geometry**. SSR/TSL/postprocess effects may have backend-specific limitations; do not declare visual equivalence without an actual WebGL2 run.

## Landscape multi-touch layout
- **Left thumb:** proportional analog move/steer joystick, full radial range and dead zone.
- **Right half of scene:** drag camera/orbit; two-finger pinch zoom.
- **Context-sensitive action cluster:** Hold Boost/Sprint; Jump (on foot), Ascend/Descend (helicopter), Horn (car).
- **Single-tap utility cluster:** Reset chase camera, next camera, fullscreen map.
- **Mode selector:** person, car, bicycle, helicopter (original mode bar).
- Held touches, captures and input keys clear on blur, background, map open, mode change, and screen resize.
- Controls respect iPhone landscape safe areas. Native map/teleport and cinematic camera popovers have non-popover fallback for older WebKit.

## Verification
- Source-level assertions verify minimum target, WebGL2 selection, native bootstrap and mobile controls.
- Original 113 Node tests must remain green.
- Rebuild offline HTML + pinned assets and run simulator build with GitHub Actions.
- **Not equivalent to device testing**: iOS 15 device/WebGL 2 render, TSL shaders, SSR and shadows, gestures, GPU/thermal/heap pressure, and signed device IPA all remain to be verified on actual iOS 15 hardware.

## Important
A successful simulator build does not guarantee WebGL2 + TSL can render the original advanced scene on older devices; if GPU limitations occur, report the exact unsupported feature and propose opt-in settings only, rather than silently degrading visual quality.
