# V15 batch plan — Revision 03, world expansion first (2026-12-08)

Owner sequencing decision supersedes Revision 02: expand the playable world and add new functions first; consolidate maintenance and optimization at the end of V15. Keep five nominal 20-point milestones and the complete field-audit scope. Preserve every existing source commit. No separate release, no IPA authorization. Prior baseline and engineering receipts: [V15_FIELD_BASELINE.md](V15_FIELD_BASELINE.md). Revision 02 is preserved in Git history (0c5e044b46bca60cbd40036431af734a3dbaf99c).

## Execution order (controlling)

Owner scope addition: include HP HUD and abstract fictional attack interactions in Batch 03 alongside existing world activities. No separate release or early maintenance sprint.

| Batch | Nominal milestone | Work |
|---|---|---|
| 01 | 0–20 | Real-world elevation reconstruction, enterable locations, exploration, transport infrastructure |
| 02 | 20–40 | Living city: NPC schedules, public transport, unified vehicle physics and road/rail fleet |
| 03 | 40–60 | Playable activities, aerial and fictional space mobility, HP/equipment interactions, UI |
| 04 | 60–80 | Consolidated maintenance: startup, city reliability, render and cadence, Blackbox |
| 05 | 80–100 | Integration, remaining maintenance and full device acceptance |

Batches 01–03 are feature-first implementation milestones, not release acceptance. Develop against existing interfaces and bounded default resource budgets; keep unfinished features opt-in or isolated if necessary. Do not increase population or resource density by default until the relevant device evidence exists. Do not change A15 visual fidelity or device support policy. Keep native targeted regression on each feature change. Only an issue that directly prevents feature implementation or safe validation may receive a minimal prerequisite fix before batch 04; document the reason, do not turn it into an unsolicited maintenance sprint. Existing P0 findings remain open and release-blocking, not deleted or downgraded. No release or IPA until authorized and gates passed.

## Batch 01 — 0–20: world expansion

- Extend authored enterable spaces and connected public locations with locally embedded assets; use existing interior domain, geometry, navigation and streaming interfaces rather than a separate engine.
- Add explicit discoverable entrances, contextual interaction prompts and functional environmental objects; preserve world coordinates and existing collision boundaries.
- Add exploration points, map discovery and location information with offline persistent identifiers. Prefer authentic NYC streetscape and previously verified assets.
- Implement features with bounded scene budgets and backward-compatible saves; targeted tests for entry/exit, interaction eligibility, offline asset references and state round trip. Visual and sustained device acceptance deferred to batch 05.
- Prepare authored railway/station, airport/runway, racing circuit and separate fictional spaceport/space-scene interfaces. Preserve NYC map identity and use explicit scene boundaries for expanded domains; do not imply all of Earth or space is already modeled.

### Batch 01 foundation — NYC true geographic elevation and grade

Owner clarification: playable main-world geometric relief and physical road/ground grades are the primary deliverable. Map modes are secondary views of the same surveyed terrain. Prioritize acquisition, ground mesh, surface-layer classification, road/foundation alignment and native collision integration before further map UI polish. Do not count map overlays or an isolated mesh harness as main-world integration. Keep default playable ground unchanged until matching render and collision assets are verified.

Owner requirement: replace flat-ground assumptions with a geographically grounded three-dimensional city across the existing playable extent. This is present-day topographic reconstruction from dated survey data, not reconstruction of pre-development historical Manhattan. Preserve authentic measured terrain relief without arbitrary vertical exaggeration. Existing terrain mesh and rendering/streaming pipeline are reusable; the original massing compiler explicitly documents flat preview road strips, and prior architecture documentation identifies outer terrain as render-only at that stage. Audit current actual surface and physics paths before replacement; do not claim every present road or borough is flat.

- Source candidates: NYC 2017 LiDAR bare-earth DEM, 1 US survey foot nominal grid spacing, NAVD88/Geoid12B; official metadata https://github.com/CityOfNewYork/nyc-geo-metadata/blob/main/Metadata/Metadata_BareEarthDigitalElevationModel.md ; hydroflattened DEM metadata https://github.com/CityOfNewYork/nyc-geo-metadata/blob/main/Metadata/Metadata_HydroflattenedDigitalElevationModel.md ; USGS 3DEP 1 m DEM for gaps/outer coverage https://data.usgs.gov/datacatalog/data/USGS%3A77ae0551-c61e-4979-aedd-d797abdcde0e . Record survey dates, licenses, coverage, checksums, horizontal/vertical datum, actual units and transformations. Verify exact metadata and dataset rights before import; no runtime links.
- Establish one authoritative local metric elevation reference tied to existing geographic origin and axes. Convert surveyed coordinates and vertical units/datum consistently, retain original horizontal footprint/IDs and distinguish missing data from zero height. Handle coastal water levels separately from dry land; no synthetic height presented as survey truth.
- Build offline tiled heightfield and stitched mesh using existing 64/256 m asset partitions where compatible. Adaptive sampling/LOD, shared boundary samples, quantization with measured error, conservative bounds, explicit no-data and source provenance; retain high-resolution source outside runtime pack. Target resolution chosen from measured storage/error budget, not by embedding all raw LiDAR.
- Reconstruct roads, sidewalks, curbs, parks, building foundations, entrances, terrain-mounted street props and navigation from the shared elevation authority. Preserve building relative height and authored landmarks. Road grades use surveyed surface where available and continuity constraints; bridge decks, elevated rail, tunnels, stacked roads, interiors and water are independent surface layers, not blindly draped onto bare-earth DEM. Unknown structural elevations remain explicitly unverified.
- Extend native collision/contact, pedestrian grounding, tire/suspension, gravity, rail profiles, camera and spawn/restore to consume matching surface heights and normals. Separate rendering and collision LOD while controlling deviation. Stable 3D surface IDs and level-aware navigation prevent accidental jumps between stacked structures. Existing legacy saves migrated/validated against the new surface, not silently teleported.
- Mandatory terrain map mode (not optional implementation): standard 2D street map, elevation-tinted hillshade/topographic mode, contour overlay, and rotatable/tiltable 3D terrain view. The player chooses the map mode, not whether the feature ships. Tap a general map point to display surveyed terrain elevation; use a labeled vertical datum (NAVD88, not an assumed instantaneous sea level). Derive contours and terrain normals from the same versioned height source as world geometry and ground physics, with appropriate map-level generalization; display data gaps rather than fake elevations. Preserve roads, buildings, player marker, navigation and map pan/zoom; do not duplicate the entire raw DEM inside map assets.
- Verified source catalog (2026-12-08): NYC official 2017 LiDAR data download catalog https://data.cityofnewyork.us/City-Government/Topobathymetric-LiDAR-Data-2017-/7sc8-jtbz/about_data ; bare earth official metadata https://github.com/CityOfNewYork/nyc-geo-metadata/blob/main/Metadata/Metadata_BareEarthDigitalElevationModel.md (raster TIF, EPSG:2263 US survey feet horizontal, NAVD88/Geoid12B vertical, 1-foot grid, land survey May 3–17 2017, public access, no listed use limitations). NY State downloadable DEM tile index https://www.arcgis.com/home/item.html?id=cdbf298473b54b659a6aeb3f2afd766a ; USGS public-domain 1 m coverage fallback https://data.usgs.gov/datacatalog/data/USGS%3A77ae0551-c61e-4979-aedd-d797abdcde0e . Verify file-level terms, tile coverage, units and actual download checksums before compilation. No raw tile download or import claimed in this planning amendment.
- Acceptance requires all map modes accessible offline; map height and terrain physics sampled at identical positions agree within declared quantization/LOD tolerance; contours and shading derive from real source data, not decorative noise. Keep terrain browsing independent of combat and isolated fictional challenge scenes.
- Implement feature foundation in Batch 01, consume surface contract in Batch 02 road/rail physics and Batch 03 air/space transitions; Batch 04 optimizes memory/streaming and Batch 05 validates. Acceptance: source coverage map, independent surveyed checkpoints with reported vertical error (provisional target RMSE <=1 m for ordinary verified ground), sampled street grade comparisons, tile-edge seam and road/sidewalk contact tests, separate bridge/tunnel/rail tests, no building floating/burial, pedestrian foot/vehicle tire contact, save migration, matched map/render/physics coordinates, offline packaging and A15/A14 device measurements. Report gaps and data dates; do not claim exact 2026 ground truth or verified fidelity until checked. Maintain existing A15 render quality and no IPA authorization.

## Batch 02 — 20–40: living city

- Add NPC destination and schedule diversity, local civilian activities, transit stops and passenger interactions, and time/weather-conditioned nonviolent ambient events.
- Implement city event scheduling with stable IDs and scoped state; use existing simulation ownership and crossing checks. Do not bypass failed leases or make unverified population increases default.
- Add local contextual feedback and map/interaction hooks. Feature-level deterministic regressions for scheduling, event eligibility, expiry and persistence; long-run reliability gate remains in batches 04–05.
- Implement unified native gameplay vehicle physics interfaces and data-driven vehicle families: sports cars/supercars, F1-style circuit cars, electric pickups including a Cybertruck-style vehicle (licensed exact model only where permission permits), passenger trains/subway, and existing vehicles. Support simulated mass, inertia, traction, suspension, steering, braking, contact constraints and rail-following with stable fixed-step updates. Evaluate reuse of the existing native physics and suitable offline-compatible third-party libraries by license, SDK/platform fit and measured footprint; no unverified dependency adoption.

## Batch 03 — 40–60: playable activities and interaction

- Add shop and venue interactions, exploration objectives, nonviolent activities, discovery/progression, offline save state, and contextual local sound cues.
- Add a fictional, non-graphic gameplay health system with normalized HP, status events, HUD health bar, optional contextual NPC status display, recovery and clear fail/restart states. Keep health separate from stamina and resource diagnostics. Persist bounded state with backward-compatible defaults.
- Add abstract game combat interactions (attack input, animation state, generic hit/miss feedback and HP state transitions) using game-only rules; avoid real-world weapon simulation or graphic injury. Support touch and controller, deterministic cooldowns and duplicate-event rejection. NPC reactions prioritize disengagement and ordinary civilian behavior. Keep simulation isolated from traffic leases and world tick; no city-wide stall on combat failure.
- Add a fictional equipment system integrated with the abstract HP and combat interaction layer: inventory slots, generic ranged game props, fictional blast-effect pickups, selection, availability, abstract charges and cooldowns, non-graphic visual/audio feedback, and bounded game-only effect resolution. Do not model real firearm operation, construction, explosive materials, placement, ignition, blast physics, realistic injury or real-world tactics. Keep effects stylized and restricted to designated fictional challenge encounters and props; ordinary civilians disengage. No real-world weapon specifications or sourcing.
- Add deterministic tests for HP bounds, recovery, duplicate events, disabled input in menus, pause/resume, save/load and touch/controller parity. Add equipment selection, abstract effect isolation, inventory persistence and input guard regressions. Feature implementation belongs to Batch 03; performance, collision/animation integration and full physical device acceptance remain in batches 04–05.
- Improve in-world and controller/touch interaction surfaces, vehicle access and spatial transitions needed by new features. Existing vehicle physics and general controller maintenance remain in batches 04–05.
- Integrate feature-specific tests, resource inventory and licensing evidence. Freeze feature scope at the end of this batch before consolidated maintenance. No IPA dispatch.

### Batch 03 expansion — unified asset, animation and presentation compatibility

- Require matched, licensed offline 3D assets for every new gameplay family; inventory metadata, correct coordinate conventions, scale, pivots, material bindings, LODs, attachment sockets and stable IDs. Reject missing or mismatched textures, skeletons and clips; do not count placeholders as finished art. Preserve original asset attribution and licensing.
- For fictional equipment, use original stylized props and non-instructional showcase animations: inventory turntable, selection transition, abstract activation and cooldown feedback, idle/holster display and synchronized stylized audio/VFX. No faithful real-weapon models or operational handling animations, real weapon specifications, loading/aiming/firing drills, or realistic explosive operation. Keep advanced fictional effects in their isolated challenge scene.
- General animation compatibility: shared humanoid rig and retargeting contract; walking/running, idle, turn, sit, reach, ordinary object interaction, door and shop interactions, NPC daily activities, vehicle entry/exit, steering, passenger seating, riding, train doors, aircraft/spacecraft cabin interactions and domain transitions. Use state graphs, blend transitions, root-motion ownership, foot/contact alignment, object attachment, camera continuity and deterministic animation event IDs. Do not let presentation root motion overwrite simulation authority.
- Build an asset/clip compatibility manifest with per-family required states, supported rig mapping, material/LOD validation and fallback policy. Track each asset as imported, bound, animated, integrated, visually accepted or blocked; no silent substitution.
- Test missing clips, invalid rig mappings, transition interruption, pause/resume, save/restore, touch/controller parity and event synchronization. Batch 03 implements and integrates; Batch 04 optimizes animation CPU/GPU and streaming budgets; Batch 05 validates visual quality, clipping, transitions and offline device operation. Preserve A15 visual targets; no IPA authorization.

### Batch 03 expansion — fictional advanced technology

Add an optional science-fiction technology branch in a separate virtual challenge domain: stellar energy pulses, fictional orbital-light effects, alien technology props, gravity-field visual effects, and abstract energy-wave challenges. These are original fictional game mechanics, not recreations of nuclear, radiological, cluster or other real mass-casualty weapons. No realistic weapon construction, operation, targeting, delivery, blast or radiation simulation. Effects apply only to fictional training targets and designated non-populated challenge props, never the real-world NYC civilian environment. Use bounded stylized VFX/audio, abstract game state, inventory and deterministic resets; do not implement real-world destructive capabilities. Integrate with HP/equipment interfaces, independent scene ownership and fixed resource budgets. Batch 03 implements the feature branch, Batch 04 optimizes rendering, Batch 05 verifies scene isolation, performance, offline assets and reset/persistence. No IPA authorization.

### Batch 03 expansion — air and space mobility

Owner-requested V15 vehicle additions: sports cars, trains, civilian jet aircraft, F1-style cars, Tesla Cybertruck-style electric pickup, fictional spacecraft, Starship-inspired spacecraft, and a fictional warp-drive mode. Exact brand/model asset use requires verified rights and provenance; use clearly labeled original inspired alternatives if unavailable. Do not silently count a placeholder as the requested finished model.

- Add civilian aircraft and space vehicle gameplay controllers with abstracted simulation of inertia, lift/drag, gravity, attitude and flight-domain transitions. Spacecraft use game-only navigation and maneuvering, not real vehicle construction, launch operations, engineering specifications or flight-training procedures. Warp is explicitly science fiction, a controlled scene-transition mechanic, not a physically demonstrated propulsion system.
- Introduce a shared vehicle registry, native fixed-step physics interface, common pose/velocity/ownership state, mode-specific ground/rail/air/space controllers, bounded collision and streaming interfaces, entry/exit, save/restore, touch/controller mapping, camera and appropriate local sound/visual assets. Keep aircraft/space systems independent from traffic and combat; no weaponized vehicles.
- Preserve current ground city coordinates; use distinct bounded rail/air/space domains and origin rebasing where required. No full-scale orbital world promised. All assets and gameplay run offline with documented license, model/LOD, material, animation and audio evidence; no runtime external links.
- Batch 02 implements road/rail and physics integration; Batch 03 implements aerial/space mobility and fictional warp; Batch 04 optimizes, Batch 05 validates. Acceptance requires controllable in-game vehicles, not static decorative assets; per-family deterministic tests for finite/bounded state, pause/resume, controller input, collision/rail constraints, scene handoff, and save round trips. Visual fidelity and real-device budget verification remain open until measured. Preserve A15 baseline settings and existing defect backlog; no IPA authorization.

## Batch 04 — 60–80: consolidated maintenance

Execute workstreams A, B and C below, including the unresolved P0 startup and actor issues, GPU performance, scheduling, power, persistent diagnostics, and Borough coverage. Retain all four earlier engineering commits and reuse validated artifacts by content hash. Verify deterministic regressions and relevant SDK checks. Workstream D/E defects are integrated in batch 05 unless a direct dependency requires earlier correction.

## Batch 05 — 80–100: remaining maintenance and integrated acceptance

Execute workstreams D and E below, close outstanding workstream A/B/C gates, validate every feature implemented in batches 01–03, and verify all 12 field findings. Run legacy/candidate independently, device stress, visual parity, controller, interior, audio and export tests. Do not mark a blocked or unmeasured gate as accepted. No IPA build or release without explicit owner authorization.

## Evidence and support boundaries

- V14 RC1 f7fb5984248eb0ace1e04d99e412520984a21861: four Blackbox exports, three unique current sessions (A15 and A14), three historical sessions. Five of six have retained traffic snapshot rejection; four show sustained fixed traffic ticks. The shared legacy simulation is implicated, but exact field cause is not yet proven. All four exports report candidateRuntime=false.
- Six iPhone 7 / A10 / iOS 15.8.3 application IPS reports: FRONTBOARD 0x8BADF00D scene-create watchdog, repeated synchronous Metal pipeline compilation in V9FurnitureRenderer.init -> NYCV8Renderer.configure -> makeUIView. Two Jetsam system snapshots: MTLCompilerService in the final NYC coalition consumes about 579 MiB resident pages, lifetime high about 613 MiB; neither snapshot identifies NYC as the jetsam victim. Do not equate virtual address space with physical footprint. Match dSYM UUID before precise pipeline-call attribution.
- A15 short-session GPU P95 approximately 60.22 ms; A14 retained ordinary frame-log P95 approximately 57.25 ms (different statistical windows and loads). A14 1878 / (11094+1878) submission backpressure. GPU command-buffer elapsed is not per-pass timing or display FPS.
- A14 only three DeviceTrace samples; QA start explicitly clears samples. Ordinary suspend/resume does not itself clear the entire recording. Cause of that particular short trace unproven. Ordinary diagnostic ring overwrites early records.
- Keep iPhone 13 Pro / A15 as primary fidelity and performance target; A14 as secondary device regression. A10 startup failure is a P0 architecture finding; test A10 separately without promising full A10 gameplay support, changing deployment target, or silently lowering A15 fidelity. Product support policy remains owner decision. No unsupported-device claim can be treated as a passed test.


## Retained maintenance workstreams and acceptance gates

The following detailed scope is retained from Revision 02. Workstream letters denote maintenance ownership, not execution order or percentage. References to batch 04/05 in the execution order above control scheduling.

### Maintenance workstream A — startup and city simulation reliability (P0)

- NYC-1501: immediately present native launcher, remove blocking Metal PSO compilation from UI scene creation. Bounded serial/asynchronous compiler admission, cancellation/retirement epoch, readiness barrier, error state and retry. Measure launch UI first paint separately from first qualifying game frame; timestamp all pipeline stages. Do not move UIKit/MTKView mutation onto worker queues.
- NYC-1502: investigate compiler-service peak alongside app footprint; split optional furniture/glass and other complex material pipeline initialization, evaluate compatible binary archives keyed by device/OS/shader descriptor/build, cache miss and corruption fallback; no concurrent compilation storm or hidden quality downgrade. Validate on cold and warm startup.
- NYC-1503: finish crossing lease consistency, local recovery for persisted nearby conflicts, obstacle validation and scoped lifecycle. Preserve existing symmetric admission and pre-lease retirement patches. Recover safely without clearing the city, dropping valid leases or jumping identities.
- NYC-1504: separate actor health, render-proof eligibility and checkpoint ownership. A healthy visual frame must not certify an invalid simulation checkpoint; transient actor failure must not permanently suppress safe visual proof or independent governor evidence. Separate reject causes, stall duration, recovery and restart counters.
- Acceptance: responsive native launch UI before expensive compilation; no main-thread synchronous PSO wait; cold/warm launch and background/foreground interruption tests; A10 reproduce and retest against OS IPS with explicit compatibility status. A15/A14 60-minute actor stress run without sustained global actor freeze, invalid lease admission, duplicate entities or corrupt checkpoint; prove recovery on forced fault and restored conflict. No new watchdog failure on supported launch targets. Existing patches are implementation evidence, not field closure.

### Maintenance workstream B — Metal rendering, pipeline specialization and visibility

- NYC-1505: separate vertex/fragment or pass GPU timing where supported, calibrated/fallback instrumentation otherwise; record actual GPU command time, CPU encoding time, geometry counts and presentation independently. Use identical routes, camera, weather and quality for A/B comparisons.
- Finish actual conservative frustum/occlusion work, shadow reuse and culling, static mesh/material batching, state change reduction, overdraw/transparency and local lighting costs. Preserve committed shadow and secondary mesh frustum work with visual parity and static proof checks.
- NYC-1511: inspect Borough candidate/visible zero counts by position and pack coverage; distinguish legitimate empty candidates, failed load, culling and telemetry errors.
- Reduce complex furniture shader compile/runtime costs with material-specific variants only if visual equivalence and fallback are demonstrated; startup ownership belongs to workstream A.
- Acceptance: A15 render scale 100%, shadow 2048, unchanged asset fidelity. Paired screenshot/scene geometry evidence including dense streets, fog/rain, night, glass and skyline; no missing collisions or landmark geometry. GPU P95 target <=33.3 ms at stable 30 FPS and <=16.7 ms for 60 FPS qualification; measured presentation P95 <=41.7/20.8 ms, average >=29/58 FPS respectively. If unachieved, report measured gap, do not mark accepted. Per-pass evidence required or document unsupported counters and equivalent external capture.

### Maintenance workstream C — scheduling, power and Blackbox 2.0

- NYC-1506: bounded GPU in-flight/admission and asynchronous uploads, intermittent backpressure debt and recovery, scheduling fairness, adaptive cadence and near/far work. Retain existing four increments; validate with A14/A15 traces and stale completion tests.
- NYC-1507/1508: persistent append-only segmented diagnostic recording, sequence/recording-segment identity, retained first occurrence and bounded pre/post-trigger anomaly windows, independent critical journal. Explicit new-recording/reset action must not destroy old segments without user choice. Preserve prior sessions through pause/resume, crash and export. Report capacities, gap counts, dropped-by-category, integrity/checksum and export scope. Bounded asynchronous writes, offline, no personal identifiers, storage cap and explicit retention/cleanup. Support incremental and full export; no silent truncation.
- NYC-1501 startup instrumentation persists before first game frame, including stage begin/end, PSO identifiers, time, memory/admission and failure, cross-link to IPS without raw personal identifiers.
- NYC-1509: matched route, brightness, power state, thermal state and recording conditions. Report active vs paused intervals, battery deltas as coarse values, FPS distribution, resource headroom, backpressure and CPU/GPU separately. No fabricated watts or extrapolation from uncontrolled discharge.
- Acceptance: forced crash/restart, start/stop/start, pause/resume, full storage and corrupted segment tests; retained first failure and valid sequence gaps; legacy export compatibility; no synchronous file I/O on draw path; prove stable memory/CPU overhead by A/B trace. A15/A14 long-run cadence and power measurements, no unfinished leases or unbounded queues, 60-minute baseline/120-minute release stress. Preserve no-IPA policy.

### Maintenance workstream D — vehicles, animation, interior and spatial continuity

- Existing steering, reverse, suspension, collision recovery, parked entity lifecycle, rider/IK/blending, cockpit/roof, room transitions, preload and persistence remain in scope.
- NYC-1510 (spatial part): scripted repeated indoor/outdoor transitions, all rooms, narrow portals, position/camera/physics continuity, save and resume from both domains. Collect separate scene-domain GPU/CPU/footprint distributions and proof.
- Include local audio and spatial continuity, scene/vehicle transitions, and actual output-route evidence; asset validation is not playback proof.
- Acceptance: no stuck vehicle, permanent parked leak, interior proof mismatch or geometry penetration in scripted scenarios; preserve A15 fidelity, test both legacy and candidate paths. Footprint targets <=1.5 GB at 30 FPS and <=1.3 GB at 60 FPS under documented matched tests, with device-specific headroom limits.

### Maintenance workstream E — controller and final integrated verification

- Feature systems implemented in batches 01–03 must now undergo integrated acceptance. Validate city simulation reliability before enabling larger population budgets by default.
- NYC-1510 (controller/audio part): GameSir Nova Pro input mapping, dead zones, triggers, disconnect/reconnect, touch/controller transition, haptics and UI; real-device playback and output-route/head-tracking validation where supported.
- NYC-1512: run legacy and candidate separately on A15/A14; do not promote Candidate based on legacy evidence. Verify lifecycle, checkpoint, resource ownership, cancellation, indoor/outdoor and identical visual coverage. Candidate default switch requires explicit evidence and decision.
- All 12 defects disposition, all maintenance workstream gates, native + Apple SDK + complete regression on exact head, paired visual and device QA evidence. A10 support disposition explicitly recorded. Reuse previous validated asset artifacts only with matching content hashes. No duplicate full world build for doc-only or source-only work. No IPA build, version freeze, release or App Store submission without owner authorization.


## Field-finding traceability

| Finding | Primary batch | Final acceptance |
|---|---|---|
| NYC-1501 startup watchdog | 04 | 05 |
| NYC-1502 compiler-service memory | 04 | 05 |
| NYC-1503 traffic/pedestrian freeze | 04 | 05 |
| NYC-1504 cross-subsystem error propagation | 04 | 05 |
| NYC-1505 GPU execution budget | 04 | 05 |
| NYC-1506 A14/A15 backpressure | 04 | 05 |
| NYC-1507 diagnostic overwrite | 04 | 05 |
| NYC-1508 trace segment retention | 04 | 05 |
| NYC-1509 power measurement | 04 | 05 |
| NYC-1510 interior/controller/audio coverage | 05 | 05 |
| NYC-1511 Borough coverage | 04 | 05 |
| NYC-1512 dual-runtime field acceptance | 05 | 05 |

Four source commits already landed (00b57eb, e3bc829, 82c695e, a6a076f); latest verified prior native run 47949500306 passed. This revision is planning only. Rebaseline scope without fabricating progress; separately report implementation, CI validation and field acceptance. Feature development proceeds before maintenance per owner instruction. The amended milestone is not automatically achieved by existing commits.
