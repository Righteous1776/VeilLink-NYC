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

## Follow-up: independently repeated binary-only startup URL audit (2026-11-08)
A direct scan of BOTH existing actual IPA builds (`VeilLinkNYC-unsigned-ios15-arm64.ipa` and the earlier diagnostics unsigned IPA) unpacked their embedded `Payload/VeilLinkNYC.app/City/index.html`. Both contain **zero active `fetch(...)` calls**, zero `new XMLHttpRequest`, zero `new WebSocket`, zero remote script/image/iframe autoload tags, zero `@import` CSS, and no `cdn.jsdelivr.net` or `fonts.googleapis.com` strings. The 27 URL occurrences in each compiled HTML include source-code comments, WebGL extension documentation, SVG/XML namespaces and one ordinary GitHub anchor. These URL strings are **not evidence of requests**.

The actual HTML compiles with `three@0.187.0`, `esbuild` and local JavaScript; the original source preview points to `cdn.jsdelivr.net/gh/mrdoob/three.js@dev` and Google Fonts, but the package's bundled HTML does not. There is currently **no verified missing startup asset URL to download**. Optional original `Inter`/`Overpass` typography could be pinned separately after license and actual usage review, but absent fonts cannot explain a blank 3D framebuffer.

**New concrete startup bottleneck:** the actual bundled city program runs `await precompileShaders()` before it registers `renderer.setAnimationLoop(...)`. Shader compilation uses `COMPILE_POOL = 16` and a scene/material traversal; slow or failing WebGL2/TSL shader compilation on iOS 15 can therefore prevent any visible 3D first frame **without a single network request**. Compiler errors inside this precompile phase are logged with `console.warn('[compile]', e)` rather than surfaced as startup failure. It is a plausible cause, **not proven from screenshots alone**.

Recommendation: after authorized PR #10 startup instrumentation, record separate times for renderer.init, geometry generation, shader warmup and first frame. Only propose staged, quality-preserving shader compilation (show full scene at first available frame; warm up remaining materials incrementally) if an actual device trace identifies precompile as the culprit. Do not invent large external asset packages just to increase IPA size.

## Verified uploaded original-source audit package (2026-11-08)

The Owner provided **`纽约城市_检查包.zip`**, 15,442 bytes, SHA-256 `ce9bec31dfc67660e762959890932428c74735f1a11d3bd62acb417aea81d85b`. This is a **seven-file audit/evidence package**, not an archive of additional models, textures, binaries or reusable offline dependencies. It contains `FILE_MANIFEST.csv`, `SHA256SUMS.txt`, `online_dependency_manifest.json`, two reports and two evidence text files.

Replayed its 69-row file manifest against the Owner's actual original `纽约城市.zip`: **69/69 file lengths and SHA-256 fingerprints match**, 0 missing/extra project files; both nested project ZIP SHA-256 (`12cc7ff9832a5f0b94262c1e48fdb0146058d4db64fafa5a93ab2e20e8e35422`) and outer ZIP SHA-256 (`ef807ea8f65c3bcb0491c4b7dfbf79cd69163e694569b3fb618d799b53716f60`) match the audit's values. The original 69 files total **17,553,084 uncompressed bytes**, which includes build-time GIS source JSON. These checks authenticate the audit *against the Owner-provided ZIP*, not independently against the upstream official repository.

`online_dependency_manifest.json` identifies original preview import-map requests from `https://cdn.jsdelivr.net/gh/mrdoob/three.js@dev/` (WebGPU build, TSL and add-ons), plus Google Fonts. The raw preview also includes a public `https://mrdoob.github.io/slop-newyork/` demo address in accompanying evidence. The check package contains **zero actual downloaded Three.js dependencies**. Present iOS build pins `three: "0.187.0"` in `package.json`, bundles it through esbuild and removes automatic external runtime loading. **Potential compatibility delta:** the original `@dev` preview is not a stable, immutable Three.js commit and may differ from r187 behavior. Do not declare equivalence or a black-screen root cause without source commit matching, exact TSL material compilation and live GPU evidence.

The audit says `net_api_hits=[]` in **original application source**, not an authoritative packet capture on iOS 15. Further downloads should occur only at **build time** for pinned, licensed dependencies proven to be required, never at game startup. An audit report should not be mistaken for the additional models or textures desired for higher visual fidelity.
