# Original UI/UX parity on iPhone and iPad — mobile-only adaptation

## Product decision (2026-11-13)

Preserve the original desktop HTML interface as the canonical game UI in the
standalone iOS/iPadOS app. The prior native translucent HUD was a separate
visual design and replaced the original toolbar, minimap and gauges; that is
not the current direction. **Do not downscale or remove world geometry,
materials, textures, traffic, lighting or postprocessing as a shortcut.**

## Implemented on this branch

1. `NYCGameScreen` displays `NYCWebView` without overlaying the alternate
   `NYCNativeHUD`. Its source is retained for reference; it is no longer
   the visible UI.
2. `NYCWebView` passes `__NYC_NATIVE_GAME_UI__ = false`, so the original
   HTML buttons, minimap, telemetry, menus, mode switch and built-in touch
   controls remain active. The WebGL2 backend fallback on iOS 15/16 remains.
3. `Runtime/mobile.css` restores radar/gauge panels previously hidden for
   touch devices. Compact landscape devices rearrange the *same* panels:
   toolbar at top, source brand and minimap at upper left, source speed/camera
   cluster upper right, mode bar at bottom center and native-to-the-HTML
   touch controls in the lower corners. The toolbar scrolls horizontally when
   there is insufficient space rather than dropping actions.
4. `Tests/original-ui-mobile-parity.test.mjs` verifies the original source
   controls, iOS bootstrap configuration and CSS overrides.
5. The unsigned ARM64 IPA workflow is triggered on relevant pull requests in
   addition to its manual and original push triggers.

## Source preservation

- `Engine/Scene`: **unchanged** by this mobile layout patch.
- `Runtime/mobile.css`: CSS only; no renderer quality or pixel-ratio changes.
- `Assets/City/index.html`: generated offline bundle. CI rebuilds and pins
  it from `Engine/Scene` and `Runtime` before any Xcode build.
- `Assets/NYC/Boroughs`: unchanged geographic data.

## Verification boundary

Source edits and a PR do **not** prove an iPhone build. Require the
`iOS simulator compilation` and `Build unsigned iOS 15 device IPA`
workflows to pass on this PR. The latter must publish an unsigned IPA and
verification manifest. An unsigned IPA cannot normally be installed directly
on a personal iPhone without separate authorized signing.

Remaining real-device checks: iOS 15 Safari/WKWebView WebGL2 shader path,
first render, camera pinch, safe-area layout on small and large iPhones,
all toolbar actions including scrolled content, map search/teleport,
simultaneous steering and throttle, app lifecycle release, memory/thermal
behavior and visual side-by-side comparison with the original desktop build.

## Acceptance

1. All original UI controls remain present and accessible; no duplicate HUD.
2. Native touch and on-screen input do not require a network connection.
3. Full local scene and borough packs are present in the built App.
4. Layout adapts to short landscape viewports without deleting panels.
5. No production or performance claims without corresponding CI/device evidence.
