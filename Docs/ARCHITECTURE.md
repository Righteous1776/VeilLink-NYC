# Architecture — native Metal migration direction (2026-12-05)

## Owner direction and implementation status

The target architecture is a native iOS/iPadOS game, with Swift/MetalKit/Metal rendering and native simulation. WKWebView and Three.js remain the legacy compatibility implementation and the reference for visual/gameplay parity, not the long-term renderer. DIRECT_MAIN applies (see AGENTS.md). V8 implementation has started: C++20 world scheduling, a stable C ABI, and an opt-in Swift/Metal logical-cell fixture. No original city renderer or device validation is claimed. The current shipping entrypoint is still NYCGameScreen -> NYCWebView. Do not switch the default until native acceptance gates pass.

## V8 concrete baseline

Swift hosts UI and the MetalKit view; C++20 owns logical world coordinates and bounded cell scheduling; Metal shaders draw a logical-cell preview. The C ABI uses caller-owned copied snapshots, with no C++ object layout exposed to Swift. This is an intentional portable boundary, not direct C++ object importing. Default gameplay is unchanged. Debug launch argument: `--nyc-v8-native-preview`. Cell width 64 m, 64 logical slots, active radius 1, resident radius 2, retention radius 3, three-second lookahead, up to four admissions per fixed 60 Hz tick. These values are provisional. Trim is a conservative mode for the preview session. The first geographic asset compiler now splits original GEO roads, block outlines, landmark footprints and borough boundaries into deterministic 64 m cells. It emits a random-access little-endian line pack with byte offsets, counts, source IDs and SHA-256 per cell. It is line geometry only, not full building meshes, land fill, material, collision or gameplay. The V8 preview now consumes this pack using indexed asynchronous reads, per-cell checksums, bounded worker admission, CPU line-cache reconciliation and Metal line buffers retained only for visible cells. A generated NativeWorld folder is embedded by the dedicated V8 build; legacy-only builds may omit it, in which case the V8 preview reports a missing-pack error. Batch 3 adds a build-only original Manhattan facade-box capture, a spatially indexed massing pack and native perspective instanced rendering with orbit camera. Original building transforms, heights, dimensions and material-class IDs are retained; flat road strips are derived from GEO widths. Cross-cell memberships share stable IDs and are deduplicated before GPU upload. The 24 MiB decoded massing cache is not total memory. Facade shaders, landmark-specific meshes, borough buildings, actual terrain, collision, gameplay and real-device verification remain incomplete. Build-only Chromium is not a game runtime dependency. V8 CI generates both packs before embedding. See Tests/Native and the V8 Native Core workflow.

## Target component boundaries

- Native host: SwiftUI/UIKit for application lifecycle, launch, input, HUD, diagnostics and persistence.
- Native world: deterministic city asset compiler (build-time), versioned offline mesh/material/instance/collision/world metadata, spatial chunks and a bounded streaming scheduler; retain source provenance, coordinates, city semantics and licensing.
- Native simulation: fixed-step world state, player/vehicle physics, traffic, camera and game rules; publish immutable render snapshots. No JavaScript in native gameplay's critical path.
- Native rendering: MTKView, MTLDevice/command queue, render graph, explicit resource lifetime and in-flight synchronization, GPU culling/instancing; gate optional features by GPU capabilities. Restore original PBR, lighting/shadows, environment, post-FX and UI semantics in measurable increments. No unapproved fidelity reductions.
- Native runtime: reuse existing lifecycle/session authority, checkpoint, black-box and evidence contracts where compatible; adapt first-frame proof to completed native GPU work plus actual rendered output. Never equate drawable clear, compile success or a timer with a visible city.
- Transport: keep future VeilLink adapter, identity, authenticated transport and encryption independent from renderer. No network requirement for gameplay assets.

## Parallel engineering lanes and acceptance

A. Host/Metal device and frame loop: visible native smoke fixture, lifecycle and failure recovery.
B. Asset compiler: inspect original procedural JavaScript geometry and real assets; export deterministic native meshes, instances, materials and spatial indices, with manifest checks.
C. World renderer: draw real original city geometry in native Metal, camera and culling; stream within measured memory budget.
D. Simulation/input: port player, camera, vehicle and traffic rules using shared asset coordinates and a fixed-step snapshot boundary.
E. Fidelity/HUD: original visual reference, lighting, HDR, shadows and post-processing; native touch HUD with equivalent interactions.
F. Verification: tests, offline launch, measured first frame, physical A15 performance, sustained gameplay, memory/thermal behavior and reference screenshots. Target stable 30 FPS as an initial engineering goal, not a verified result or a permission to reduce fidelity.

Lanes may develop concurrently using explicit component contracts and scoped direct-main changes. A representative real-city scene must be rendered before claiming a native port; a triangle fixture only proves the Metal path. Preserve the legacy implementation until real-device native acceptance, then make native default and keep legacy only as a reference. No automatic fallback that hides a native failure.

## Legacy architecture (historical baseline)

- **Engine/Scene**: immutable user-supplied original city files (source-manifest.tsv), licensed MIT; geographic data may additionally be subject to ODbL/NYC attribution.
- **Scripts/build-offline.mjs**: builds complete scene dependency graph (Three.js r187, WebGPU/TSL) into `Build/City/index.html`; no runtime CDN imports. Never changes geometry or textures.
- **Apps/NYC-iOS**: independent SwiftUI application embedding a local-file WKWebView, landscape orientation and isolated JavaScript message handler.
- **Runtime/bridge.js**: an intentionally passive protocol boundary, no actual Bluetooth/LAN link and no encryption keys in browser.
- **Packages/VeilLinkCoreAdapter** (future): independently tested Swift Package for game transport and security; inspect original VeilLink protocols before porting.
- **Data flow**: native owns peer identity, authenticated encrypted transport and message acceptance; renderer owns visuals and game actions. Players store same city files locally. No 3D world streaming over BLE.

## V8 visual evidence gate

The native CI builds and packages both world packs, then a separate simulator job launches `--nyc-v8-native-preview`. It requires a completed Metal command with nonempty massing and a landscape screenshot with measurable central scene colors. Screenshots, GPU log and result JSON are uploaded even when the gate fails. This is a smoke heuristic, not an original-fidelity comparison or physical A15 performance result. Unknown-width source roads remain in the line pack and are explicitly counted rather than assigned invented widths.

## V8 facade metadata v2

The massing pack retains the four original WALL_KINDS values (-X,+X,-Z,+Z) and original per-material instance seed formula. The native shader uses material-specific window widths and floor heights plus wall types with analytic antialiasing. This is an initial facade approximation, not TSL/PBR parity. V2 is deliberately versioned; old massing v1 packs must be regenerated. Native GPU completion logging records increasing instance counts rather than only the first partial frame. No screenshot or real-device success is implied by these changes.

## V8 batch 4 — original static mesh streaming

Build-time capture extracts the original landmark meshes (including instancing and fitted world transforms) and early Manhattan grid geometry (seawall, road deck, raised sidewalks, curbs and median hedges). It excludes the 60 km water plane and the later park, pier, waterfront and borough stages. Triangle clipping conserves original area and assigns cell-local vertices; the separate static v1 pack is streamed through the existing checked reader with a 32 MiB decoded-cache budget. Metal uses the same perspective as massing and original geometry, but flat normals and approximate base material colors; UVs, textures, original shading and collision are not yet ported. Existing road strip previews remain. GPU completion logs distinguish static triangles from massing. All packs are mandatory for this experimental entrypoint; the legacy default is unchanged.

Batch 4 visual smoke requires both massing and static-triangle GPU completion counts plus a nonblank landscape screenshot heuristic. This does not establish that every landmark is visible or that original materials are equivalent.

## V8 batch 5 — native driving fixture

An opt-in Drive/Orbit toggle reuses the observer coordinates. Swift copies verified resident massing and ground triangles into C++ cells only when both packs have completed. C++ fixed-step acceleration, signed reverse speed, steering, swept disc vs oriented building boxes, and ground-level barycentric query govern movement; unknown cells or missing ground stop movement. The prototype vehicle proxy and third-person camera are diagnostic, not the original model, suspension, wheel/traffic or camera-collision port. Ground is inferred from low nearly horizontal static triangles, not a verified road navigation mesh; sidewalks may be traversable and landmark-specific colliders and elevated routes are incomplete. If the observer is inside a building, use Orbit to find a clear starting position. No automatic teleport. No changes to default shipping entrypoint.

Batch 5 CI includes a Swift/C++ integration harness that loads 25 actual Midtown cells from both resource packs and queries the shared C++ collision/ground implementation over a deterministic grid. It checks that both clear and blocked locations exist and that removing the cells restores the waiting state. This is a data/logic integration test, not touch gameplay verification.

Visual-smoke follow-up: an earlier V2 run logged 118 completed GPU instances and a nonblank color heuristic, but returned portrait-sized screenshots and therefore failed. V8 now requests landscape geometry on iOS 16+ and logs actual UIKit orientation and view bounds. The updated gate requires actual landscape layout; display-native portrait pixels can only be normalized when independent layout evidence exists. Raw screenshots are retained. This is not a waiver of the visual gate.

## V8 batch 6 — original sedan and local traffic

Build-only capture exports original sedan geometry, normals, UVs and part IDs, plus directed lanes and legal link metadata from the original road-network generator using curb, grid and landmark obstacles. Later street-detail obstacles and signal behavior are excluded. The native prototype indexes lane metadata and simulates up to 48 local cars at 10 Hz with same-lane following and conservative end-of-lane stopping; it does not traverse junction links, simulate signals, buses, pedestrians, or player/NPC collision yet. The original sedan mesh is drawn with approximate Metal materials for both player and local traffic; wheel articulation and original material parity remain pending. SwiftUI steering, separate accelerator/reverse pedals and speed display replace the combined driving joystick. Camera shortening uses existing ground-level collision probes and is an approximation, not full 3D camera collision. Graph metadata is loaded once, not the full world mesh. No default entrypoint or IPA change.

## V8 batch 7 — junctions and scenery

Actor schema v2 includes original cubic Bezier connector control points. C++ validates endpoints, samples arc length, follows the connector, and transfers vehicles to the destination lane; a single global reservation is a conservative first gate, not scalable per-junction signal coordination. The separate render-only scenery pack captures original plazas and park meshes before furniture, and original borough bridge/tram mesh output without building/trees; it uses a 32 MiB decoded cache separate from collision ground. The harbor plane uses the original -2.2m level and original extent with a bounded observer-local flat-color draw. No water shader parity, bridge driving, tram animation, borough building export, waterfront piers or vegetation port is claimed. No default entrypoint change.

Batch 7 follow-up: replace the global junction reservation with conservative overlapping expanded Bézier control-hull AABB exclusion and destination lane reservation. Independent connectors can proceed concurrently; spawns avoid reserved connector zones. New synthetic tests require at least two simultaneous disjoint connector traversals. This is not yet full intersection conflict geometry, signal control, or cross-lane collision handling.

## V8 batch 8 — outer borough buildings and visibility

Capture original borough building list after island/landmark additions, preserving base elevation, dimensions, rotation, sRGB tint, style and seed in 64-byte records. A separate 256m cell pack retains duplicate memberships for intersecting boxes and deduplicates IDs for drawing. Resident radius 3 and prefetch radius 4 are provisional; 32 MiB decoded cache. CPU conservative frustum sphere rejection excludes wholly invisible cell bounds, not GPU compute culling. Native facades approximate original materials and analytically average distant window patterns; no asset deletion or geometric HLOD is applied. Actual CPU submission and GPU command timing plus selected decoded-cache/GPU-buffer bytes are shown in diagnostics, not total process memory. Outer land mesh, special landmark meshes, collisions and full scenery parity are still pending. Default entrypoint remains legacy.

Batch 8 regression repair: batch 7 scenery compiler incorrectly wrote its index as world-static.index.json, replacing the unrelated static pack manifest. The output stem is now fixed, and CI verifies all binary/index pairs, every cell digest and actor mesh digest before publishing artifacts. Native reader reports exact mismatched pack and schema/size metadata. Swift harness samples both scenery and borough records. Earlier simulator evidence at run 47471794432 passed; this does not certify the newer packs.

## V8 batch 9 — GPU-driven borough visibility

After conservative CPU cell rejection and stable-ID deduplication, a Metal compute pass tests individual building bounding spheres, atomically compacts visible IDs, and writes MTLDrawPrimitivesIndirectArguments.instanceCount. The following render pass uses the indirect instance count and original source records. Compute and render are encoded in the same command buffer with tracked resources; each in-flight frame owns scratch buffers. Completed GPU counts are read only in the completion handler. No change to original asset geometry. This is frustum culling only, not occlusion or geometric HLOD; it requires Metal compilation and GPU execution validation.

Batch 9 outer terrain: extract original borough land, bulkheads, Palisades ridge and special landmark mesh group before generic building instancing. Clip triangles to 256m cells using the existing area-conserving compiler, stream with 24 MiB decoded cache and draw through static Metal pipeline. Material colors remain approximate, terrain is render-only, and vegetation/bridge driving are not included. CI verifies the new pack alongside all previous packs.

Batch 9 pressure policy: C++ streaming pressure levels are reversible. Serious thermal state suppresses predictive/cache cells without changing the near resident radius. Critical thermal state or memory warning temporarily keeps active cells only; a warning has a 30s hold and recovery requires a 10s cooldown. Coarse stores also drop prefetch or temporarily shrink demand radius. No permanent asset deletion; near visible range may temporarily shrink under critical pressure, so this is not an unconditional fidelity guarantee. Unified logs record measured CPU/GPU time and selected cache/buffer bytes, thermal and pressure levels once per second. Not total memory, FPS or true-device stability certification.

Batch 9 build repair: the corrected batch 8 resource packs all passed full hash verification and Swift sampled reads. Xcode then rejected the long optional-coalescing diagnostic expression due to type-check complexity. Batch 9 splits error collection and CPU/GPU sums into typed subexpressions, corrects the terrain pressure call, and tests 256m triangle clipping. Await fresh iOS build for confirmation.

## V8 batch 10 — runtime lifecycle and diagnostics

Native preview now tracks boot, Metal initialization, streaming, first qualifying same-command-buffer GPU completion, running, suspension and terminal failure. First-frame evidence requires >100 original massing instances and >100 static triangles in one successful command buffer without resource errors; it is not pixel-level proof. A bounded 128-event journal captures frame telemetry and failure detail; current and previous session snapshots are exportable as JSON from the native menu, with periodic local persistence. Explicit restart and resume reconstruct a new renderer and restore only validated observer coordinates and camera yaw, never old physical/GPU resources. No automatic fallback or default entrypoint change. Restore is an observer checkpoint, not full gameplay/NPC persistence. CI includes pure Swift journal/checkpoint tests and native core restore tests.

Batch 10 visual gate: require a new session, same-command-buffer first-frame event, at least five frame-metric samples, legal candidate/visible counts, no terminal runtime failure, and production Metal compute-kernel fixture success (two visible and two rejected instances). Existing landscape and image heuristic remain mandatory. This is a simulator smoke test, not a physical-device benchmark.

Batch 10 startup watchdog: 60 accumulated active timer seconds without a qualifying first frame enters explicit terminal failure, leaving the black-box and restart UI available. Background gaps are not counted; the transition races atomically against actual GPU completion. The simulator workflow additionally terminates and relaunches the installed app with --nyc-v8-resume, requiring an independent new session restore record and first-frame event. This is observer recovery only, not full save-game fidelity. Timer thresholds are provisional.

## V8 batch 11 — Native Integration RC1

NativeRC is a separate optimized Xcode configuration with NYC_V8_RC, version 0.8.0 and bundle ID com.zeostudio.VeilLinkNYC.nativeRC. It boots native directly without launch arguments; existing Debug/Release and legacy V7 entrypoints are unchanged. The device CI job builds iphoneos arm64 with signing disabled after compiler, C++ and simulator compile gates, verifies bundled packs, architecture/platform and Metal library, and packages an unsigned IPA plus commit/hash manifest. It is a test artifact, not an installable signed app or release; physical device validation is outstanding. Simulator visual acceptance remains independent of the device build job.

Batch 11 diagnostic report adds a rolling 120-sample performance window with completed-command rate, CPU/GPU P50/P95, and peak selected cache/buffer bytes, thermal and pressure state. Suspensions reset the window; unavailable GPU timings are excluded. Export includes hardware model identifier (not serial number), iOS version, physical RAM, display refresh ceiling and build metadata; RC builds embed the Git SHA. Completed-command rate is not measured screen presentation FPS, and sampled P95 is not every-frame P95. No data leaves the device without explicit export.

RC acceptance is a separate dependency gate: validates exact IPA SHA-256, Payload structure, embedded Git commit, every bundled native asset, and source-matched Debug simulator runtime/restore evidence. It uploads an automated acceptance JSON only on success. This does not certify the optimized device binary's execution; no GitHub Release or signing is performed. See Docs/V8-RC1-DEVICE-TEST.md.

## V8 batch 12 — RC evidence alignment

The simulator now compiles and launches the same optimized NativeRC configuration and bundle identifier as the device package (different platform SDK). Its embedded Git SHA is checked before launch and recorded in initial and resume evidence. UIKit layout and geometry GPU completion logs carry the runtime session ID, so prior sessions cannot satisfy a new session's evidence. Raw screenshot hashes are bound into the automated acceptance report. This strengthens provenance but does not establish pixel-perfect scene fidelity or actual physical-device execution.

Batch 12 startup readiness: preflight all 14 offline files; pack open failures become explicit terminal diagnostics. First qualifying GPU completion additionally requires all active massing/static cells, opened scenery/borough/terrain indexes, and validated vehicle graph plus GPU mesh. Empty indexed cells are valid. Movement is suppressed before first qualifying frame, and suspended renderer draws stop. Checkpoints require the same resource readiness. The fixed Midtown geometry-count threshold remains a diagnostic limitation for restoring sparse areas; this is not a universal world-start criterion.
