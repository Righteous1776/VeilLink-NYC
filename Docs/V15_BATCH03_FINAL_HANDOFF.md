# V15 Batch 03 — FINAL HANDOFF / 第三批最终工程交接

Owner unified development directive, 2026-12-15: **independent Batch 03 development ends; Batch 04 inherits every outstanding task, module, interface, defect and maintenance duty.** Batch 05 retains independent final acceptance. No release freeze, IPA packaging or publication. No production change, deletion, revert, CI cancellation, or history rewrite in this handoff.

Audited main: `474264c709f2f5c32fe727e88a310b9d0f0a9d33`. Last Batch 03 development/ledger commit: `2696fb84b54a1f53801e645a5e8bfd9505cf5ff4`. All existing code/test/doc commits preserved. The SHA of the commit adding this document will be recorded in Issue #22. Other agents may append commits; this snapshot is not a freeze.

## 1. Actual completion and scope

**13/20 = 65%**, seven open acceptance gates (35 percentage points); 80% not achieved. Equal 5-point gates, no partial credit, no repeated credit. Retrospective baseline 11/20; A2 and D3 subsequently accepted. Not total V15 progress or release/device readiness. Prior 1000 effective lines/20-point iteration targets were not consistently met. Retain acceptance standards. The [acceptance ledger](V15_BATCH03_ACCEPTANCE_LEDGER.md) is incorporated in full, with historical commits, evidence, failures and cancellations; [controlling plan](V15_BATCH_PLAN.md), [field backlog](V15_FIELD_BASELINE.md), [Batch 04 prestart](V15_BATCH04_PRESTART.md) remain controlling except former scope ownership.

| Gate | Status | Evidence / remaining condition |
|---|---|---|
| A1 | PASS | Outdoor exploration, ordered visits/revisit; 49289930025, 49289930125 |
| A2 | PASS | Durable retail checkout/refund/use/review/journal; 49310036650 ledger job 151724791042; 49428041348 ledger job 152145531055 |
| A3 | PASS | Venue geometry/navigation and local lodging lifecycle; 49289930025; not continuous main-world proof |
| A4 | PASS | Local cues and feedback; 49289930025; physical listening pending |
| B1 | PASS | Bounded game HP, recovery/access; 49289930025 |
| B2 | PASS | HP HUD and explicit restart; 49289930125 |
| B3 | PASS | Save compatibility, protected recovery and retained progression; 49289930025, 49289930125 |
| B4 | OPEN | Actual default-world status and recovery; native implementation/UI fixtures pass, actual gameplay integration unverified |
| C1 | PASS | Exploration touch/controller commands, 49289930125, 49426965099; physical controller pending |
| C2 | OPEN | Actual retail/venue modal touch/controller lifecycle; simulator failure 49428041348 |
| C3 | OPEN | Actual seamless main-world entry/exit and shared mobility ownership; standalone contract only |
| C4 | OPEN | Actual interaction and camera continuity in default world; legacy portals are not acceptance |
| D1 | PASS | Exact licensed original walker source/geometry; 49289770676, 49300806322 |
| D2 | PASS | Rig/pose/graph and original walker binding; 49289770676/49300806322 |
| D3 | PASS | Real original Metal GPU/lighting; 49426964981, independent 49428862724 |
| D4 | OPEN | Required animation roles and reviewed live cross-rig mapping |
| E1 | PASS | Original civilian/fictional ride source assets and isolated GPU; 49200458421, 49201314318 |
| E2 | PASS | Bounded parking registry, frame/resource accounting and portable owner bridge; 49277713221 |
| E3 | OPEN | Actual fixed parked vehicles in expanded default world, local physical access and entry/exit |
| E4 | OPEN | Integrated civilian/fictional mobility domain transitions, control and durable save |

A 4/4; B 3/4; C 1/4; D 3/4; E 2/4. Seven gates are the remaining-task count; each includes multiple subtasks below. No partial implementation is newly accepted.

## 2. Full task reconciliation

Original plan: geographic exploration, shops, venues, nonviolent activities, progression, persistent offline state and local sound; fictional HP/status HUD/recovery/restart, optional contextual NPC status; touch/controller interaction, vehicle access; matched licensed source assets, materials/LODs/sockets, unified humanoid rig/retarget and motion graph with foot/contact, events, root-motion ownership and camera. Owner expansions: sports cars, trains, civilian jets, F1-style cars, electric pickup inspired by Cybertruck, fictional spacecraft including Starship-inspired and fictional warp, reasonable game-only behavior, controllable vehicles, player/NPC ownership, fixed local parked refresh across actual expanded geography. Batch 02 road/rail and physics; Batch 01 terrain/spatial geometry; now all Batch 04. Exact brand assets require rights; no full Earth/orbit simulation. Owner 2026-12-09 withdrew combat/equipment substitutes, arcade, collectibles, concept archive, fictional gallery/chart/pattern contests. **Cancelled by Owner, not outstanding; never reintroduce/count them.** Preserve old save decoding. 2026-12-12 local fixed parking, not visitor-only area. 2026-12-15 one continuous main world supersedes older menu/portal/lab as normal access, no mandatory loading, teleport or separate playable world. Ordinary walking/vehicle travel through actual entrances; contextual controls operate mechanisms only. DEBUG diagnostics may remain explicitly isolated. Existing civilian/fictional scope only.

All Swift paths below relative to Apps/NYC-iOS/NativeV8 unless otherwise stated. References incorporate earlier complete implementation details and source pins; where old docs describe separate rooms/labs, these are historical rather than compliant final gameplay.

| Task | State | Code / exact continuation |
|---|---|---|
| Tours, map/minimap discovery, Preview Walk, waypoint, credit, revisit, persistence | Implemented A1 | NYCV15PlayCatalog.swift, NYCV15PlayModel.swift, NYCV15PlayRuntime.swift, NYCV15PlayProfile.swift, NYCV15PlayPanel.swift, NYCV8Preview.swift; preserve installed sidewalk graph, unchecked endpoints clearly marked |
| Commerce shelves, cart, stock, purchase, refund, supplies, paid journal/review | Ledger PASS, UI OPEN | NYCV15RetailCatalog/Ledger/Commit/Review/Journal/Model/Admission/Controller/Outlet.swift; NYCV15RetailPanel/ReviewPanel/JournalPanel/InventoryView/HUD.swift; V15PlayRuntime atomic profile, no second wallet; RetailCommit/Review/Ledger/OutletHarness, V15RetailUITests |
| Source cafe, checkout/espresso, market facade/entry, shelf markers/labels | Local source bound/candidate, continuous entry OPEN | NYCV15RetailEntrance.swift V15RetailAccess.frontage/entry, NYCV15RetailSpace/Mesh/SourceProp/LabelLayout/LabelRenderer.swift, NYCV15RetailLabel.metal, NYCV8Massing.metal; original shader marked bay is not physical aperture; exact source and procedural product supplement distinguished |
| Pavilion lobby/gallery/cafe/concourse/platform, route/map | Local navigation, old room switching incomplete | NYCV8Runtime.swift V13InteriorState/V13InteriorRoom/mesh/grid/action; NYCV14EnvironmentModel.swift V14InteriorScene/V14InteriorAsset; NYCV15IndoorGuide/IndoorRoute/PavilionMap.swift; NYCV12SimulationHost.swift interiorAction; actual walk through authored doorway required |
| Lodging reception/check-in/out, rooms 201–203, rest | Local A3 PASS; continuity OPEN | NYCV15Lodging.swift V15LodgingLayout/Action; V15PlayRuntime.claimLodgingRest, V15LodgingRestReceipt/Admission; NYCV8Preview.publishInterior journal scope; max 25 game HP once per stay UUID, capped 256 claims |
| Care and hospital ward/two corridors | Source/local integration; world continuity OPEN | NYCV15CareAccess.swift, NYCV15Hospital.swift, V15CareObservation, V15PlayRuntime.recoverCare; actual room geometry with portal endpoints, 0.125m cells, forward source-ready and retained return; no real medical procedures |
| Civic recreation court and diner | Court local source 1556 tris/9324 connected cells; diner zero admitted walkable cells | NYCV15CivicCourt.swift, NYCV15VenueRegistry.swift, Tools/CI/analyze-v15-civic.py; exterior not loaded during court; no invented sports gameplay/real addresses; diner exterior siting unresolved |
| HP/status, HUD, explicit restart, care/rest and save | B1–3 PASS, B4 OPEN | NYCV15PlayProfile.swift V15Wellbeing; NYCV15PlayRuntime.swift; NYCV15PlayModel.swift; NYCV8Preview V13VisitSample.gameStatus; V15GameStatusGate, discrete 5-point provisional fictional status; actual default-world status/recovery and NPC optional status not accepted |
| Audio/local cues | A4 PASS; actual listening/mix OPEN | NYCV12CityAudio.swift, NYCV12AudioModel.swift, pinned cafe FLAC + fallback, serial audio owner, effects preferences, pause/interruption teardown; check door/shop/NPC/vehicle/rail/cabin ambient cue coverage |
| Continuous entrance and dynamic door | Standalone contract PASS, no production caller; new door harness FAIL | NYCV15ContinuousEntrance.swift V15EntranceCrossing.prepare, V15ContinuousEntranceRegistry.review, V15EntranceMovementAdmission.advance, V15EntranceTransferGate.admit; NYCV15DoorMotion.swift V15DoorMotionSpec.pose, V15DoorRigidPose, V15DoorMotionController.prepare/advance/qualifiesOpening; source aperture, world facade and matching render/contact not admitted |
| Original walker/lighting/LOD | D1–3 PASS, near-crowd original runtime | NYCV15WalkerRenderer/Presentation/LOD/Motion/SkinReference/SupportEnvelope/Evidence/GPUTest.swift, NYCV15Walker.metal, NYCV15AnimationGraph.swift; no live player/rider substitution |
| Shared motion compatibility | D4 OPEN | NYCV15RigCompatibility.swift, NYCV15RigContract.swift, NYCV15AnimationGraph.swift; run, turn, sit, reach, door, shop, entry, exit, seat, ride missing original roles; review NPC daily acts, object attachment, steering, rail doors, cabin, transition, interruption/contact/event/root-motion, actual camera |
| Civilian air/fictional space and concourse | DEBUG diagnostic only, E4 OPEN | NYCV15AerospaceMotion/Panel/Exhibits/ExhibitCamera/Concourse.swift; six source exhibits, 24m authored platform not walkable source aircraft/hangar/airlock; no normal menu launch, full-world entry/flight/save outstanding |
| Fixed parked fleet | E1–2 PASS; E3/4 OPEN | NYCV15AerospaceParking.swift, NYCV15AerospaceParkingOwner/Frame/Draw/Metal/Handoff/HUD/WorldRender/PixelTest.swift; NYCV15ParkingMobilityBridge.swift; host fixedVehicleMap/fixedVehicleReadySlots/fixedVehicleStatus; four source families baggage tractor, civilian airliner, fictional shuttle/cargo ship; last batch-specific proof zero production admissions |
| Other Owner vehicle families | Shared scope incomplete | Sports/F1-style/electric pickup/rail/civilian jet/fictional spacecraft/Starship-inspired/warp; transport lock and Batch 02 controls, Batch 01 geographic revision; actual fixed placements, NPC/player driving, real entry/exit, reasonable game-only controls, refresh and save, no separate spawn menu |
| Full device/visual/performance/reliability | OPEN | iPhone 13 Pro A15 and supported iPad/higher-performance devices, offline, original visuals/model detail/scale, sustained memory/thermal/frametime, startup, collision, input, camera, audio, save and rollback |

Detailed incorporated permanent records (each contains source, tests, prior scope and unresolved limits):
- [Activity foundation](V15_ACTIVITY_FOUNDATION.md), [City play](V15_CITY_PLAY.md), [Retail entrance](V15_RETAIL_ENTRANCE.md), [Retail space](V15_RETAIL_SPACE.md), [Retail source props](V15_RETAIL_SOURCE_PROPS.md), [Lodging](V15_LODGING.md), [Care source](V15_CARE_SOURCE.md), [Hospital](V15_HOSPITAL_RUNTIME.md), [Civic source](V15_CIVIC_SOURCE.md), [Court](V15_COURT_RUNTIME.md), [Region/venue](V15_REGION_AND_VENUE_INCREMENT.md).
- [Scene assets](V15_SCENE_ASSET_APPLICATION.md), [Walker runtime](V15_WALKER_RUNTIME.md), [Walker LOD](V15_WALKER_LOD.md), [Aerospace concourse](V15_AEROSPACE_CONCOURSE.md), [Parking handoff](V15_AEROSPACE_WORLD_PARKING.md), [Shared mobility](V15_SHARED_MOBILITY_HANDOFF.md), [Transport assets](V15_TRANSPORT_ASSETS.md).
- [Full acceptance history](V15_BATCH03_ACCEPTANCE_LEDGER.md); source history remains in Git. Newest evidence here supersedes stale snapshot percentages.

## 3. Defects, technical debt, priority and exact recoverable breakpoint

### P0 — retail actual modal (C2)
49428041348 ledger job 152145531055 PASS, simulator job 152148238827 FAIL (three tests). Tests/Native/UITests/V15RetailUITests.swift:20 accessibility element nyc.v15.retail.add.water missing in testTouchPurchaseReturnAndPersistentJournal and testUnpaidReviewInvalidatedByStoreAndEpoch; testControllerReviewAndGameSupplyUse also fails. Check actual V15RetailUITestScreen vs V15RetailPanel presentation, identifier visibility, layout/scroll, context/admission and controller neutral/edge routing, then real venue. Do not weaken assertions or blindly extend wait. Keep paid ledger/stock/profile atomic. Successors 49429973072 and 49427371851 were in progress at audit; preserve, inspect exact fresh job results. No gate credit yet.

### P0 — door native regression compile failure and interface (C3/C4)
49432893815 job 152162264790 FAILED Tests/Native/DoorMotionHarness/main.swift:9:104–105: function return arrow accidentally split into ` - >V15DoorMotionSpec` in a7097c6578b6254d8a780897e567201b2fc306a4. Correct normal Swift return arrow; inspect remaining fixture formatting and rerun native-development, planned 808 transform cases not yet verified. No fix committed during transfer (Owner stopped independent work). 49431072217 job 152156059153 PASS 1460 bidirectional rotated/perspective entrance cases and movement admission; 49431613200/49431694100 PASS domain-frame/retirement. NYCV15DoorMotion controller requires actual owner's collision/render receipt and reviewed mechanism. Review held-tick progression, immutable source range, same poseVersion/tick/world/generation, failed commit mutates nothing, no catch-up; reviewedMechanism Bool alone not source-pinned authority; approved registry required. Registry unregistered domain hold must not block normal world walking outside actual qualified doorway. Revalidate exact-plane reversal, frame conflicts, stale evidence and contact before integrating. Test synthetic fixtures only.

### P0 — actual movable geometry and common main world (C3/C4)
49431694118 PASS original six-model aperture audit 3088 triangles/108 profiles, all closed source poses blocked. Actual separate hotel door_wall_leaf_geo 622 tris and mall shop_front_shutter_geo 192 tris; independent audit may omit primitive only counterfactually, never production. 49432714065 PASS 230 rigid hypotheses, hotel 68/184 supported all within vertical envelope, mall 31/46 supported only two inside original vertical envelope; all 1604 and 610 tris retained. Local free-center widths 0.270052 m and 4.439766 m after footprint allowance are diagnostic, not physical door width. No physical sweep certified. 49433090968 authored GLB audit PASS: hotel leaf node origin [0.0173763,1.052,-0.0325000], 0.469412875m from X edge (center-like, not verified hinge); mall origin [0,1.745,0.055], 2.55000019m from X edge; no authored animation channels on ancestry. Must explicitly review and author appropriate mechanism/pivot, validate against adjoining source walls, overhead storage and dynamic occupancy, keep all triangles/materials. Rigid upward shutter candidate is not proof of roll-up storage. V14InteriorAsset.draw uses same placement for every part today; implement reviewed per-primitive pose in existing native Metal renderer and shared C++ collision/contact, normals and textures unchanged. Use actual geographic facade openings, two-sided support/contact, shared budget and completed Metal frame. Do not fake opening by disabling collision or shader-only doors.

Legacy V13InteriorState.apply / NYCV12SimulationHost interiorAction moves to local anchors; generic pavilion accepts clear outdoor anchor, market uses marked facade, hospital/lodging/court have explicit local transitions. Replace normal flow with physical entrances/exits and shared visibility/contact/streaming; source assets currently room-at-a-time and exterior may unload. 49429857292 failed before build at staging; original artifact contains V8SimulatorApp.tar.gz, f141abdd fixes extraction only. The historical legacy world test is not continuous-world acceptance even if it passes; existing 0.10m/0.10rad tolerances are thresholds not measured. Keep diagnostic-only, do not delete valid assets/legacy save recovery. Complete real uninterrupted walk, current source/render/collision parity, same world/player identity, camera/velocity, both perspectives, checkpoint/restart, touch/controller, offline. No artificial teleport or separate playable world.

### P0 — fixed parking and shared owner (E3)
Batch 01 candidate 110-cell/29-cell geography not sufficient; shared candidate revision cc093e551b0d2329d7585f90839763d5a2dedd151bb32c1fae847c714b5b8f25, artifact 16677677488/CI 49117632662, Swift 49117735867; Batch 02 owner bridge b03aadf6/49117517351. Peer ACK in Issue #22 but no batch-specific real slot admission established. Read both final handoffs/latest source; align actual cell/slot and ground, native contact and mesh envelope, original source IDs, render frame witness and active revision. Existing registry + render + simulation host fixed-map hooks; connect same owner to actual parked vehicles; walk to door, drive/ride, physically exit, persistent ID and game-time refresh; failed handoff rolls back, retirement fences, no secondary player/vehicle owner. Do not infer producer admission from candidate artifact. No remote menu spawning or invented geographic truth.

### P1 — actual gameplay state (B4)
c855af59 atomic care admission+retry; a948b7a lodging receipt fence; c41bd61 status and 379bd0e8 UI fixture. Prove actual qualified default-world contact status → original HP/profile/HUD → local recovery via venue or supply → explicit restart/save reopen. Scope guards (pause/photo/epoch/passenger/indoor), stale frames, durable rest claims and refund/stock; no duplicate profile. Review V15InteriorActionStamp.room range vs V13InteriorRoom raw 0–4, V15RetailID token scope of venue-specific IDs, care/lodging monotonic times (review risks, not confirmed bugs). Optional NPC contextual status if enabled; no arbitrary population density increase. Preserve legacy save defaults.

### P1 — matched animation and quality (D4)
Original 55-joint source only idle/look_around/walk/wave. Ten required roles missing. Exact CC0 intake 13 stylized 7-joint models/416 clip entries and seven BVH sources; 13 sprint and 39 ordinary object/pickup motions have changing rotations; 13 sit/13 drive are static held poses; turn source candidates await mapping. No reviewed axis mapping/full articulation, no live cross-rig binding. Use original compatible sources/rights, explicit rest-basis/local rotation mapping and limb-length/contact/event validation; no substitute stylized art, no fabricated clip. NPC/player/rider/vehicle steering/seat/entry/exit/train door/aircraft/space cabin/ordinary interaction states and interruption/camera must be verified. Shared state graph retains simulation root-motion owner. Original 3 LODs, maximum eight near-crowd actors, 1 LOD0/2 LOD1, 60000 triangle cap, 24MiB family budget; entry 5/11m, leave 7/14m, source selection 22/25m. Existing approximate material shader and +/-8cm visual grounding not full PBR/IK. Physical device/crowd performance not accepted.

### P1 — fictional/civilian mobility (E4)
Existing game-only diagnostic motion and models, not actual default-world playable travel. Integrate physical walk-to-vehicle/cabin/exit, single owner/time/identity, game-only reasonable bounded motion and controls, pause/rearm, collision, camera, save/restore and real regional travel; fictional warp uses continuous in-world authored transitions, not separate menu or real aerospace operations. All existing civilian families including requested sports/F1-style/electric pickup/rail/air/fictional space; license-approved models or explicitly labeled original inspired alternatives. No placeholder as final. Keep DEBUG diagnostics, retain exact original mesh. Verify touch/controller and device.

### P2 — global performance/visual/audio/backlog
Current interior cap 48MiB, ward 42000 tris; no combined exterior/interior sustained resource proof. Review GPU residency/retirement/streaming, stale HUD callbacks, native lighting/textures/material roles and original geometry, foot/contact, visual clipping, audio playback, real hardware. Original V13/V14 field bugs (road bricks, collision volumes/vehicle reverse, camera roof, traffic lights, landmark penetration, status strip, touch/controller, startup, Blackbox, resource lifecycle) remain in V15_FIELD_BASELINE and other handoffs; no silent deletion/downgrade. Batch 04 now owns all. Optimize losslessly toward IPA <500 MB, report measured feasibility and request adjustment if needed; no actual IPA until separate authorization. High-performance Apple adaptation without sacrificing A15/13 Pro. IP/issuance integrity via platform signing, build provenance, symbol/release hygiene and rights; no invulnerability claims. Batch 05 independent final actual device validation.

## 4. Exact commit and CI evidence

Recovery commits:
- care atomic c855af59e4d65700f869d139b094ca0c4705eccb; lodging a948b7ab2a2a1e0162e139b21921a9b09259f641; old fixture corrected 44e92c0ecd445645876576ed8ac64fbd17061db0.
- status c41bd61ab92cf4503926b05c9919eb5bf327cfcc, UI 379bd0e8ef9b513ad9bea938035ad8ec9016f403; actual contextual scope 541d57c8ad2697fd689b1e993813bca3eab06219; legacy camera checkpoint 0b1de95ceab1c26cbd60335975e962bcbc7a3367; old-world CI 3cda1e8e6fc2283b4154cd628e342383a92d3aeb, tar repair f141abdd5554a0025413440df6d29e1f6d2628f8; Linux ledger 67e74b9f3c5e9039c3880f726b3599eaa782ae98.
- stationary contract f4ac7db1b6a59a78926fe859af0f84dae460ba4a, 1460 fixtures ab68ceb30cb723f61a1fb478f85e2664d0688aa6, movement review f7b4c76f5e05ae37354a60ed285901dc8b8037a7 and test 4c80bed0aab687d5a0f5658268dd0a6925405188; domain conflict 4dce5d57d0052c1df6e7aacb580a2f868cd03d31/cc22538547524d86586064a0adf296a7619836be.
- aperture audit 9a00d6b133e06854f84561a94e15ab30128700aa, tests 42b9fc46a89441d840a00f00334b5b122530f96e, CI ddc2ab0d1ebf731c8343a92e4b317eb88f376c8f, blocker attribution b894f64d75df3dcfe5d72a372a1298b809455ccc/86ba0b2ec46fd33527fe412c541d3e5bb499c93d.
- rigid source audit 2c4674494a4da7b9f7288a4862bc0eeebc144faf, tests b7dc24cc4c64286715066bc70e043da23879738e, CI 9131ad9ed01c15c70aa81220148b295bbed4b3e2.
- rigid native controller 414c9835593b0e82541f854036eae194873fcebc/held tick d664b612ebec0ce9613cf7572051bd83e37097cd; failing harness a7097c6578b6254d8a780897e567201b2fc306a4, workflow 3eda58bdcf9273bf55bcc44f4bdfc7e580a70975.
- authored nodes c122c3fa4a7b09a50cb8cdc8dbef6c0f10db5990, tests a01b3fb72b9795ead9537aece0fc92b23fb31e8e, CI adc677005ab1691a70bb6febe0a530e3e9681432.
- raw GPU bbe02f672593c9e74cce89ef12da212bc3c36816/independent replay 9a91a1a0dff9f114d3ae6960692b9feb9fd0d206/direct CI db5d35bfce597625e880a9dfa77ab4e8a064cb71; animation audit ccc9a36d884bd4da39b7d14c1294cc995f2fc01f/1136a685badcdf3d7a9ebc357e8e5f4f350d2bf9/93aa95dec01ef10eae33a96d8bb6682d8bbb8b25.
- Owner architecture 5bf2ab6346387808a128531a19ccd44ba04511e9 / e8f57c4bd83cba38871a647712c2ce9853c378bd; Issue #22 comments 7718559015, 7719045267.

| Run ID | Observed state | Evidence / action |
|---|---|---|
| 49432893815 | FAILED | Swift job 152162264790 syntax as above, no 808 PASS |
| 49433090968 | PASS | 152162945370 exact GLB hierarchy; no authored hinge approved |
| 49428041348 | FAILED | Ledger PASS 152145531055, simulator FAIL 152148238827 |
| 49429973072, 49427371851 | In progress when audited | Preserve, no cancellation; recheck live result |
| 49429857292 | FAILED | Legacy world tar staging; f141abd extraction repair, rerun status not reverified |
| 49426964971 | CANCELLED | Apple SDK source check |
| 49431694118, 49431513147 | PASS | Actual original closed-pose geometry and blocker attribution |
| 49432714065 | PASS | Real source rigid poses, deterministic replay |
| 49428862724 | PASS | Direct original GPU, job 152148402688 |
| 49431072217, 49431613200, 49431694100, 49430860616 | PASS | Continuous entrance fixture / movement/frame contract |
| 49428041289, 49426965099 | PASS | City activity/status UI, not actual default-world recovery |
| 49426964981 | PASS | Original GPU XCTest job 152141740429, 66.814 s, 30 views |
| 49428041395, 49426965005, 49313753137 | PASS | Native status, lodging and atomic care |
| 49429052228 | PASS | Original role source audit, no D4 binding |
| 49310036650 | Ledger PASS | 151724791042; later simulator shared parser failure |
| 49311464669 | Ledger PASS, simulator cancelled | No UI acceptance |
| 49313753181, 49313753104 | CANCELLED | Activity simulator / retail predecessor |
| 49311504222 | FAILED | XCTest background assertion acquisition; not pixel fail |
| 49426965012 | FAILED | Old lodging API harness corrected 44e92c0 |
| 49427814475, 49427814351 | FAILED | Shared JourneyPanel parse corrected afca8c8 |
| 49429552894 | FAILED | Interior action scope marker PASS, unrelated immutable GameplayHarness fixture fixed ee599b3 |
| 49306977089 | FAILED | Shared JourneyPanel parser, repaired f6022867 |
| 49289930025, 49289930125, 49289770676, 49300806322, 49201314318, 49200458421, 49277713221 | Prior accepted targeted evidence | See ledger and source-specific docs, not re-run today |
| 49116204505, 49117632662, 49117735867, 49117517351, 49200825239, 49200795301, 48213389101 | Historical handoff/source IDs | See V15_AEROSPACE_WORLD_PARKING.md and V15_SCENE_ASSET_APPLICATION.md, reverify live state before new credit |

CI URLs: https://github.com/Righteous1776/VeilLink-NYC/actions/runs/<run-id>. Historical ledger plus Git history is permanent index; no claim all repo-wide historical runs were enumerated/replayed. Connector batch limit prevented exhaustive refresh. No cancellation or rerun initiated in this transfer. Preserve all still-valid artifacts, check expiration, regenerate from locks. Other unverified statuses remain unverified.

| Artifact | Run | Content / exact SHA256 receipt |
|---|---|---|
| 16067270694 | 47828924921 | V14 retained simulator tar, source f7fb5984248eb0ace1e04d99e412520984a21861, artifact digest 9f0ccc20d8220c84478f30ed71fb04fb4e5ddae66d6420d3f42be650055727c9; extract NativeWorld only, not prior executable |
| 16241322543 | 48213389101 | Source scene pack, regenerate from pinned source |
| 16752101676 / 16752691188 | 49289770676 | 32-file original walker 20,262,378 B and evidence; fce06d15804dbc93b2f6d171c2a9b9b806b9c0d21a0789f37f29c89760e31bfc |
| 16827942301 | 49426964981 | Actual GPU XCTest evidence |
| 16828772712 | 49428862724 | 30 raw HDR files 15,728,640 B; max position 2.3841858e-7, normal 1.7881393e-7; report 8852ac6b3a8560412c0ef9225261d2aa71002e002b69896d7fe88e8370320542 |
| 16828615254 | 49429052228 | Animation source role report 5928360788e45c355ee1ef793e2caed40a02b7fd5cf2af7b076cad9bb5a96178 |
| 16828942072 | 49431513147 | Original aperture e4981fe77932c7ceb4b0a435d302a756b864bb79dc6e6a0f99b7c77e1f02ed9a; expanded blocker SHA 9efd13ff31906f7761b26cfc13bcc6b3f00e626dee2e938923a0fa3c261078c7 |
| 16828948057 | 49432714065 | Rigid full-source poses 98cb6c6833d116a32ac0f0528bf98a2641c1bd52df038523cecf9797150fc880 |
| 16828783447 | 49433090968 | GLB authored nodes ff083a056a629861fbe96fae10d15d13ae467482c4b9c808036ddbc20c6477a7; artifact digest fe87b6fcda84abc6402ed0f44f6be1564da45e19700d657d81273d1ff3c5cf1d |
| 16711543698 | 49200458421 | Parking 65,352,988 B/197,470 original LOD0 tris, 76245ff2b0ead2e9db2bc92953f5ee8b871c478f18a26113b9f09380cdb32849; candidate only |
| 16677677488 | 49117632662 | Batch 01 candidate world, not activation |

## 5. Resource inventory and reproduction

Exact immutable lock links (file-level source URLs, SHA256, sizes, attribution, license, dependencies, LOD, animations). Preserve original archives and every valid mesh/material/texture/audio/animation. Original staging may be large; build-time only. No runtime network. Original 4 scene archives / 41 GLBs + one FLAC CC0 as declared; 38 static variants converted and 3 skinned variants retained. GLB meshopt, quantization, KTX2 BasisU, original ETC2/native geometry, original walker 55 joints/57 nodes/359 frames/4 clips, 27997/8999/1799 triangles, 59235 palettes verified, RIG.json/localtrs. Cafe FLAC Joseph Sardin/BigSoundBank recorded Brest, France not NYC; local source-ready audio, final listening pending. Original shop props checkout/espresso and aid/care/civic source; retained original floor/ceiling/door/room materials. Unbound/partial: source hangar/cabins/exhibit structures, diner exterior, remaining room/venue variants physically connected, stylized candidate animations, vehicle original models and fixed placement, source audio across new domains, unverified material/LOD/sockets. Do not infer all imported members are bound. Per-source asset status is documented above and in scene/parking/walker/care/civic docs; file-level production binding must be checked against actual runtime, no exhaustive per-member live trace completed here.

- [Tools/CI/v15-scenes-lock.json](https://github.com/Righteous1776/VeilLink-NYC/blob/474264c709f2f5c32fe727e88a310b9d0f0a9d33/Tools/CI/v15-scenes-lock.json) — Git blob 278da7dc47f07e2b94a46a04fa8e1e268ed99119
- [Tools/CI/v15-transport-lock.json](https://github.com/Righteous1776/VeilLink-NYC/blob/474264c709f2f5c32fe727e88a310b9d0f0a9d33/Tools/CI/v15-transport-lock.json) — Git blob 60033db83c2791f1c9a6d58cc2720f3409a8728b
- [Tools/CI/v14-character-intake-lock.json](https://github.com/Righteous1776/VeilLink-NYC/blob/474264c709f2f5c32fe727e88a310b9d0f0a9d33/Tools/CI/v14-character-intake-lock.json) — Git blob b6d56aafcc9aba197681244a154ef528b035fd2c
- [Tools/CI/v14-environment-lock.json](https://github.com/Righteous1776/VeilLink-NYC/blob/474264c709f2f5c32fe727e88a310b9d0f0a9d33/Tools/CI/v14-environment-lock.json) — Git blob 8ebf6a3a8ebbe1964284fd11d7e5adfdbe763f83

Regeneration and checks: Tools/CI/prepare-v15-scenes.py, convert-v15-walker.mjs, verify-v15-walker-pack.py, verify-v15-walker-direct.py, stage-v15-retail-props.py, analyze-v15-care-navigation.py, analyze-v15-civic.py, stage-v15-aerospace.py, stage-v15-parking-metal.py, verify-v15-parking-bundle.py, measure-v15-parking-envelopes.py, stage-v15-aerospace-preview.mjs, verify-v15-aerospace-preview.py, audit-v15-interior-apertures.py, audit-v15-door-motion.py, audit-v15-door-authored-nodes.py, audit-v15-animation-roles.py. Workflows native-development.yml, v15-interior-apertures.yml, v15-world-interaction.yml, v15-walker-direct-gpu.yml, v15-animation-role-source.yml, v15-parking-handoff.yml, v15-scene-assets.yml, existing source-check and retail/city UI. Historical archive files may be retrieved from pinned commit with sparse checkout; no re-download external models.

### Scene archive/member inventory
**V15_SCENES_AND_INTERACTIONS_AVIATION.zip** — 10740173 B, SHA256 c98a59e49849338b12eed3e140be234505e9eda1b5de93bd129ba52c0a54d88b; staging 855a6482d0bf11d9e63a6c9481b1e281d53dd9d2

| Member | Bytes | SHA256 | License |
|---|---:|---|---|
| aircraft-hangar/lod0.glb | 2957104 | 6d3f1e75ddaf448ff35dc1031f47016e2f878d0cb87a8ec0e5699970b370297d | CC0-1.0 |
| aircraft-hangar/lod1.glb | 1080512 | edae926d6fa6c7b11f18d285f54eb4f55064ef2f706016dbeeac366cfaab7c65 | CC0-1.0 |
| aircraft-hangar/lod2.glb | 311580 | bbb3e8bb5cebd6b7d99460a345880dc45070670de1cfb63b7b8abf78774b1cc7 | CC0-1.0 |
| baggage-tractor/lod0.glb | 2819204 | 15f59f862360e5e78dbc42f328df1a519fb54453ea1238bc414f65fd3d6d607a | CC0-1.0 |
| baggage-tractor/lod1.glb | 962356 | c0a16046effc860ccf352481ccc8f182a4ebad8a6c840965d19f11d66b14132f | CC0-1.0 |
| baggage-tractor/lod2.glb | 259620 | 693b92d1d97eaf9938e0172b0669d9a106e0796065d3f66466872293131ed101 | CC0-1.0 |
| jet-bridge/lod0.glb | 1459596 | 83b816880f83d7aa1a094f442f867a4bc625cef40044fb7dd28387ece95c3af8 | CC0-1.0 |
| jet-bridge/lod1.glb | 610532 | c7f51cc9d009e92be4b715f9d4ed7f4a27877802da084da20f08fc7b6457f8e1 | CC0-1.0 |
| jet-bridge/lod2.glb | 200440 | 19ca4c45935fb7d4f6bc82359f373fdfd6bd4bd9bae368f7f185db7fe16c732d | CC0-1.0 |
| narrowbody-airliner/lod0.glb | 1504188 | 77022c6c7b9f72633af2e0b9e28a010ee856ebbaaa4e1ffa5d5559756e520e54 | CC0-1.0 |
| narrowbody-airliner/lod1.glb | 678336 | 5782f2eb63717e2fa89ae5bc26a435b91c5dec92b57297ae05bb935d7918a735 | CC0-1.0 |
| narrowbody-airliner/lod2.glb | 272212 | 08913137a795d96be688f120a16e629de58659e98034b3ac0958b813eb69f475 | CC0-1.0 |

**V15_SCENES_AND_INTERACTIONS_SPACE.zip** — 10545153 B, SHA256 c1195485177d549dfc9a115768a8d3e870d937989d0dd76d1919b771691dd5ad; staging 855a6482d0bf11d9e63a6c9481b1e281d53dd9d2

| Member | Bytes | SHA256 | License |
|---|---:|---|---|
| cratered-stony-asteroid/lod0.glb | 475940 | 18415d2963d37ec166f7f73866bdcf5447f65728fd7a0033b871c07a3740c2b5 | CC0-1.0 |
| cratered-stony-asteroid/lod1.glb | 183508 | f422264e8c1e41c184fbb91030192e50894bcdd3e5dd1c02768753133abc3c15 | CC0-1.0 |
| cratered-stony-asteroid/lod2.glb | 60252 | 3d1e10caa4c967ee817591fac8eddd10fb6f6e4e1810c545b939a812d3343447 | CC0-1.0 |
| scifi-airlock/lod0.glb | 762572 | 4410c023443ac747ae98302e3a6043d4ac0e204c29e37dd4bfacdbcee703ac8b | CC0-1.0 |
| scifi-airlock/lod1.glb | 366348 | 14d19cc9e623880de8bc7e47fba2865662623d1c447660ebfbe47dba365c5b5c | CC0-1.0 |
| scifi-airlock/lod2.glb | 181324 | a3615fc63ada085950edd3d3f3e262f350ee4d3b35d741d62242e78569fa8cb8 | CC0-1.0 |
| scifi-bridge-room/lod0.glb | 746704 | 4579803cd64aa9226c9d68cd6ea4cd739b68f10fbe390115a3e426caa4d551df | CC0-1.0 |
| scifi-bridge-room/lod1.glb | 304520 | 4c716f521985b47096ec78154466208c932561a8f6aed57863a944594ed9ad96 | CC0-1.0 |
| scifi-bridge-room/lod2.glb | 138152 | a15433aceeb9715153de76041793a052bcd2ca167d6f200a3251dc6c68fd8b90 | CC0-1.0 |
| scifi-freighter/lod0.glb | 2827444 | 053e9b6449b3544795b41b62f0623038bdecc8f4250ec4ae2db7a7c40fe666f1 | CC0-1.0 |
| scifi-freighter/lod1.glb | 967512 | e24fa74712ae55ff0296142c66450c68559b51e51364cbd5f04f6defaa0f02c1 | CC0-1.0 |
| scifi-freighter/lod2.glb | 329328 | 958b09a1a30b97bbb99f5d0e4aba41d755c9d9c2960b221caeb5769737524402 | CC0-1.0 |
| scifi-hangar/lod0.glb | 1161940 | f6eef55e0c96972ab5f0078568352ce7b48cc5faae65f294543da23114b40c67 | CC0-1.0 |
| scifi-hangar/lod1.glb | 565420 | 12c510ed98605097c230ad390e6b0b01e7b24376a2c05e78bbc24e0f3bf10fb8 | CC0-1.0 |
| scifi-hangar/lod2.glb | 216168 | 38d7ebe19492e80e54c1228dddf0faf9da5622432ebfb01c92bfa4eae7a4020b | CC0-1.0 |
| scifi-shuttle/lod0.glb | 2289060 | a4c00ffd3e6c8d8ca769f7be5be029057668b671f078645678b5af619fc966f7 | CC0-1.0 |
| scifi-shuttle/lod1.glb | 780504 | 6389df7e4437f9f37b3b843b3272ea1918f4731f893cd96abe442b8c1273b879 | CC0-1.0 |
| scifi-shuttle/lod2.glb | 277332 | 06b3c83de9734dccc0dfa1feaf6f8a93963f4c6a35097c6c35a9761775403e1e | CC0-1.0 |

**V15_SCENES_AND_INTERACTIONS_CITY_LIFE.zip** — 12840248 B, SHA256 f46b093eb8dfd382553f1624d126a66c40554c189ace00ec012b4ec1cadf608b; staging 855a6482d0bf11d9e63a6c9481b1e281d53dd9d2

| Member | Bytes | SHA256 | License |
|---|---:|---|---|
| basketball-court/lod0.glb | 1274696 | 7a7ec4a82e3430b9d9e919c0555febd1e348ba0073d8abc0a69f21482e0f346c | CC0-1.0 |
| casual-walker/lod0.glb | 1789516 | 60f7fec2c35fc46b848d99da4c67f43213eea6d8464aa05ac683ffacf2a576d7 | CC0-1.0 |
| casual-walker/lod1.glb | 671280 | ed578eebe688843f684391719158a08bf454665fd63f16df6b4745a57cffda9f | CC0-1.0 |
| casual-walker/lod2.glb | 250212 | 9ae23cac191eb57ca75750b9af94afb0c909ab257b6868843a4de6cf16004734 | CC0-1.0 |
| checkout-counter/lod0.glb | 349064 | ff14ef70d30827703197525d0917a03e88b2cff07de6559e04b99f77cb21bd92 | CC0-1.0 |
| espresso-machine/lod0.glb | 1305264 | b306a8822cbe9ef4017a9007906843e89586aacd6824324103317428defd991d | CC0-1.0 |
| first-aid-kit/lod0.glb | 968600 | 6ab3bca60737f897f6e671154341c72e3c806e661e6407a47833927645be59e8 | CC0-1.0 |
| hospital-corridor-end-doors/lod0.glb | 1573328 | 80527a9c4601329bd17647d88a01c776223ef1a58f0ea03379ad725eb64a9466 | CC0-1.0 |
| hospital-corridor-straight/lod0.glb | 1518260 | 93cb8c6f47a20de0de51df5cd74ba995d270b0bb058494a2b4398dc2e283cba2 | CC0-1.0 |
| hospital-ward/lod0.glb | 2641516 | 673fcc743fcb84cb1fd01253526902b4067a4711f2b7e7a194d0cca4a1ecfcf2 | CC0-1.0 |
| roadside-diner/lod0.glb | 1665556 | 1384cfca71740be76dc74e28a215a716d8ba37863dac1595b30a98771d48222d | CC0-1.0 |

**V15_SCENES_AND_INTERACTIONS_AUDIO.zip** — 11697663 B, SHA256 ae5bf483e1371fac7d3292eaa118fbc98a74ccefa87875d0e752d6e16dcb11fb; staging 855a6482d0bf11d9e63a6c9481b1e281d53dd9d2

| Member | Bytes | SHA256 | License |
|---|---:|---|---|
| coffee-shop-at-the-capucins-first-60s.flac | 11701510 | 958e1553006f075991584fee7892a914c0145d9e6340913363efebba0b444b19 | CC0-1.0 |

### Shared transport archive/member inventory
**V15_TRANSPORT_SOURCE_RAIL.zip** — 13291324 B, SHA256 c1dc81a729768d176c6142cf66c94379ed1b0aa8e8201e06ffa998b8000ccb4a; staging 9687180c5d3c71562059e5bb9ef8c6aff6a208ec

| Model/member | Bytes | SHA256 | License |
|---|---:|---|---|
| diesel-locomotive / diesel-locomotive/lod0.glb | 2718376 | cce406b8158e43b4d91edf6f1782a65004e3b600bb0588d118b234824312b69e | CC0-1.0 |
| diesel-locomotive / diesel-locomotive/lod1.glb | 1076932 | a9012bb956c067a753fd912e80d5d155cbf4af4701ca5d429c48a47f03cd683b | CC0-1.0 |
| diesel-locomotive / diesel-locomotive/lod2.glb | 220552 | bb78888dfb3506b51eaafadd2b08cc58acd8694bd46af8349e39e92ccdde79c0 | CC0-1.0 |
| passenger-coach / passenger-coach/lod0.glb | 2909872 | d3d83ade23724e0da562355b82cd28c864cd699384c4b922a82b43e844140565 | CC0-1.0 |
| passenger-coach / passenger-coach/lod1.glb | 1153808 | fe2cffa2265d56197fb77d39b495ccd97f6227f0f13e9650bda206d4910cf0c6 | CC0-1.0 |
| passenger-coach / passenger-coach/lod2.glb | 218856 | b9ad97432e3463c24fcd7f3af12277202c1d935cfa970a7c20fee12225986432 | CC0-1.0 |
| metro-train-car / metro-train-car/lod0.glb | 2791688 | 4f35f9bf619b5f4e72743e14d86dc75f72f4e2b0e3614313e30c239b0323c6ab | CC0-1.0 |
| metro-train-car / metro-train-car/lod1.glb | 1133520 | 1f1f057a56cb11a9d1d7953577a40fb6e0c90600a0f37a7b59bb077f47ca3701 | CC0-1.0 |
| metro-train-car / metro-train-car/lod2.glb | 245156 | a3e805c15c7cbefd764e0511d43ac4f69acf7cf7457f51bbb1a43db77ccb79a4 | CC0-1.0 |
| rail-track-straight / rail-track-straight/lod0.glb | 998460 | 21f1a3025dc722c7463e67c0113cc7fbe1c2254606065e50de91d33d34e412ae | CC0-1.0 |
| rail-track-straight / rail-track-straight/lod1.glb | 310928 | ce4e0ca2b898d553febe65d237f286602a1e672f97bada9482bc4ec090e81a56 | CC0-1.0 |
| rail-track-straight / rail-track-straight/lod2.glb | 95568 | eb44bb388731619cebf1c3e977575188977e1b96569633a0b0721d9c13c0b0e1 | CC0-1.0 |
| rail-track-curve / rail-track-curve/lod0.glb | 1499004 | 2ee8aa1c960769b8c7c14b92d57a260b151fb7d598216ed9602ab3bcab46f20d | CC0-1.0 |
| rail-track-curve / rail-track-curve/lod1.glb | 424720 | a9e0335b0da95c981bf47465e4deb04193c4413a864efc2c9cf94e2492f54a1a | CC0-1.0 |
| rail-track-curve / rail-track-curve/lod2.glb | 129124 | d3c6631613bdc771b8c2d47a63c5af32b64616b6e4b07420c735d6f56ccb2949 | CC0-1.0 |

**V15_TRANSPORT_SOURCE_ROAD.zip** — 14106257 B, SHA256 bf26181117ea29ecb6fa0505b4a5265b7974b9e59751a879003d435ff8f398f1; staging 9687180c5d3c71562059e5bb9ef8c6aff6a208ec

| Model/member | Bytes | SHA256 | License |
|---|---:|---|---|
| electric-gt / electric-gt/lod0.glb | 2271860 | 2e436afb1791544717627c2f2a2089292c2c804bacb494bddf5dd86f091533e8 | CC0-1.0 |
| electric-gt / electric-gt/lod1.glb | 827560 | 3cc3e0028fb7fec0fd50f59715550a587cd67e609cb4b4fd9391734377aaec81 | CC0-1.0 |
| electric-gt / electric-gt/lod2.glb | 114892 | 0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837 | CC0-1.0 |
| muscle-car / muscle-car/lod0.glb | 1656504 | ecf099c15c25ef42f42d5778932b2907307d03468c9abd86776c83db1f69c12d | CC0-1.0 |
| muscle-car / muscle-car/lod1.glb | 310236 | 51c027d41d8a07be99491784f1157f5f73c18f6a478cb11868c30d47b49e79ed | CC0-1.0 |
| muscle-car / muscle-car/lod2.glb | 116064 | b6be8eecc7b9ca2984af4d3393955e74fc2a9ed98f9ac6201a57eab9f2d9da39 | CC0-1.0 |
| supercar / supercar/lod0.glb | 6942580 | 60b2270427220e045af1fa8368b9107021c473178045eb8fa2395698b4e183ab | CC0-1.0 |
| supercar / supercar/lod1.glb | 2015316 | 7c43eb11cbd921c9c23b6767c0b0d94f7084dff76680479bec94c7cb0bde5dd9 | CC0-1.0 |
| supercar / supercar/lod2.glb | 332728 | 9278523285d0eca3f14025ed2ca4108474803313ff90dfbf7ce63a3c2c8cf5e1 | CC0-1.0 |
| formula-car / formula-car/lod0.glb | 1206256 | 2ab5f663afa09effe72e049c60f00f3e06d488f0007ba628f53d06c56ea98722 | CC0-1.0 |
| formula-car / formula-car/lod1.glb | 495816 | 0634fd22f26d8802d657e796e224b2ab6c867e87f21e40ca506f787d734b5846 | CC0-1.0 |
| formula-car / formula-car/lod2.glb | 164200 | a5afc0c2888a2a1f9f6b9324448362896157172e1c6f2b9fb3c57e00425818ed | CC0-1.0 |

**V15_CYBERTRUCK_STYLE_PICKUP.zip** — 1448808 B, SHA256 973a379eb9cdb890d63f658e6eb6be0da9bfe50720314ccda4b977b5c08e5972; staging 9687180c5d3c71562059e5bb9ef8c6aff6a208ec

| Model/member | Bytes | SHA256 | License |
|---|---:|---|---|
| futuristic-electric-pickup / futuristic-electric-pickup.glb | 1448008 | 304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c | CC0-1.0 |

### Character/motion/dependency source inventory
Source commit 4a622a29ca0f80b38d70b62d4d24ac680252f77a.
| Member | Kind | Bytes | SHA256 | License |
|---|---|---:|---|---|
| V14_BATCH07_MODELS.zip/characters/LICENSE.txt | license | 704 | 92aba6c40f4d09ea7c637c50b36147946632e5ade3c0296ca78be1effcd81661 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/Textures/colormap.png | dependency | 10852 | 3aba07b39c13e9fa9a02cba6246fdd9d711bb15702e00e10ad84595b25452f95 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-female-a.glb | model | 269200 | 10e4f70e4279913b4f78134c9eeb699a11091cd4b452ecccf9d2b27b32206320 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-female-b.glb | model | 249988 | 3a0e6c3e431ae9d2016c2c9a91ec3abe8bb45243016a5cae80cbde0b61f8f2a9 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-female-c.glb | model | 249904 | 163ed5cb5b130177a64724efd9cf4f681fd73d7072f4f9b83ed584307dad870a | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-female-d.glb | model | 255988 | 788767a12ed89cea1c6b2617be1a9b7ddd999e9ed283baaac7cddfbe69720ccf | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-female-e.glb | model | 245116 | 265a52129eb18106c16aa25863ef691c97eb959a19b43f63857df933f6439b58 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-female-f.glb | model | 256600 | 67ec9b7d30a59f292dbd9a864cc4ef118f98b156203f2285addb1ab6997f9106 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-male-a.glb | model | 245232 | c1cba637e1d946822df07385fabf9d1bc55255ce19e0e8f7124d767e03987126 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-male-b.glb | model | 238300 | 81464391ab3291bc78d23c33d5a5313cfab43469285a8e1f02b974aecbd4f943 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-male-c.glb | model | 259876 | 6bb3b1ac8b196fd005dd5cb73621cd88d8a44d1f0f92fcf0c03f3b47ac9b9a74 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-male-d.glb | model | 243700 | bded80fb516310186bf151b040696295395043b520a77d09533e20445dd4c02a | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-male-e.glb | model | 235644 | 7b67dbd3b1873a8182e78b1764db008496e4c3b871db59f45ed224852c238fd4 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-male-f.glb | model | 247520 | 83fa60802557199778ab606e5ee3b2da2140ef35839ac4fb557ef95dbac9c5d4 | CC0-1.0 |
| V14_BATCH07_MODELS.zip/characters/character-male-g.glb | model | 263036 | 14e4b60c26a330b8dcd52f1e5a36ba124869600f9fa94075fbc6a4665f6f6525 | CC0-1.0 |
| V14_BATCH09_AUDIO_ANIMATION.zip/animation/SOURCE-TERMS.txt | license | 628 | 94d0edb64cb4c90e53847490398922566e2ee29ccb9ecf1b8fb4f89ca37a4a17 | CMU Motion Capture Database terms |
| V14_BATCH09_AUDIO_ANIMATION.zip/animation/walk-normal-07_01.bvh | animation | 241149 | cdfa9eb68a9e5a684a401fd8776be6a477272f9174cb80dd14e5dad6b736d82b | CMU Motion Capture Database terms |
| V14_BATCH09_AUDIO_ANIMATION.zip/animation/walk-slow-07_04.bvh | animation | 341928 | 214f247a78c37e65450d38bfd1c2bb63c0d69a39d76cf20db99d4ec18e9d9532 | CMU Motion Capture Database terms |
| V14_BATCH09_AUDIO_ANIMATION.zip/animation/walk-brisk-07_12.bvh | animation | 201765 | 39a3de0fc98beda340df2cbbc62bd4e528eb09cce5b5d11bbc05f62e0a799bda | CMU Motion Capture Database terms |
| V14_BATCH09_AUDIO_ANIMATION.zip/animation/turn-in-place-69_16.bvh | animation | 843841 | 7f99fe5e6c1019c77b9e2b5d8b872226d71d4cff627a4181aa47b6a2e1902263 | CMU Motion Capture Database terms |
| V14_BATCH09_AUDIO_ANIMATION.zip/animation/turn-in-place-opposite-69_18.bvh | animation | 790012 | 7ca026524368751b82c3adca6ca6855e3b9e95bd278cc275929e6aed96c7d1df | CMU Motion Capture Database terms |
| V14_BATCH09_AUDIO_ANIMATION.zip/animation/walk-turn-right-90-69_20.bvh | animation | 413120 | 0c0fd03bfab2231ee17071262a0a91c4308c7a6a560bfc94f35708b7ddd1c3c3 | CMU Motion Capture Database terms |
| V14_BATCH09_AUDIO_ANIMATION.zip/animation/walk-turn-left-90-69_24.bvh | animation | 322435 | 0450ab19de96c28ab3d079e7770a23f2ea7986266c58e63a2fa9d2319036f74d | CMU Motion Capture Database terms |

### Original V14 interior assets (full dependencies in linked environment lock)
Source revision 4a622a29ca0f80b38d70b62d4d24ac680252f77a, archive V14_BATCH15_INTERIORS.zip. Native MODEL.json pins in V14InteriorAsset.Kind and audit-v15-interior-apertures.py.
| Model | Original GLB SHA256 | License |
|---|---|---|
| apartment-room | e1e2d25701acf123dc38fb77757d6cf80a552053b4e4d8dd74a05a48254fafd1 | CC0-1.0 |
| ticket-hall | 6454defcf237421c237a411a693595bedc47443b5105cd5f6bb898b3b21b7d8a | CC0-1.0 |
| metro-platform-end-stairs | ac4dca6c008c837e3bb39cc0d614291f36c51979d78d20b126b7226d2feb89b5 | CC0-1.0 |
| metro-platform-section | ced59f5bb1e14803a00463384f3e1c3812f3aad59d4ab33ecf146500d1edb039 | CC0-1.0 |
| metro-platform-back-wall | 3ca4cace53c52245688b770a941de908fe1e978af7d725a3c5b744c80261a943 | CC0-1.0 |
| metro-platform-column | e90a70b9cfe25ed5f0a17f3396ab8ce7d04f74c6ba76dece7fdf32601abd01aa | CC0-1.0 |
| metro-platform-vault | 2ce6b7416dba17ad64efa4c95bdd01f5732b5d1a68a802e019a1a371d2627ce6 | CC0-1.0 |
| metro-platform-lamp-run | ceedc1bcab0aba35771679cc545e64286105bcee607d9d478200f9206fbad93a | CC0-1.0 |
| hotel-corridor-lift-lobby | 201552adebe43eb6ec2ac9baf70fffe02eb5520548f1bb5440e946a9dbbfa8d5 | CC0-1.0 |
| hotel-corridor-door-wall | e5eefe64f0828cfc2e0a29d7149cc266a7a7b12b771f40da9baaa26eff5e6c27 | CC0-1.0 |
| hotel-corridor-floor | 5b628d85e7e0f10dc989d693e2d972f2be71bceef0d69903cad01201f2e99644 | CC0-1.0 |
| hotel-corridor-ceiling | c5e5abea3d05cb73554a99fffeba3bfd75d101eae8ed0bf31fa2c12f1d2d6f85 | CC0-1.0 |
| hotel-corridor-wall | 71e13a8cb9a8be18cda6589bcc235c432226261f21fea78097f326151cef6259 | CC0-1.0 |
| empty-mall-shop-front | ccdf76552dab4c0d8a08ce4eb89f22b4217b8c34d5333ceef542ee8a9ed45e3a | CC0-1.0 |
| empty-mall-floor | b795d1b872497e8ae8f4cf1dadc5c36ae1a4e385f9e1e946bc9521c473de87bc | CC0-1.0 |
| empty-mall-wall | d31ed9337ee00adabec924ffac576cf05df1ce1cebc34b67d40cee72a00fae7a | CC0-1.0 |
| empty-mall-ceiling | 7b33e89694061857aaf27e82dce85faf3b75dd1810834bfbafca46ed322515e7 | CC0-1.0 |
| coffee-bar-counter | dc945cde3958e1c33fb920fcc61a260d6c755c31a8197a5666db0f8f42275f39 | CC0-1.0 |

## 6. Unified integration order and standards

1. Read all three handoffs, latest main, Issue #22. First repair known compile defect and actual retail UI lifecycle, preserve valid CI, use exact fresh evidence. No isolated UI counts as continuous spatial acceptance.
2. Align exact world/geographic revision, ground/facade openings, collision, streaming and unified owner with former Batch 01/02; use one player, world, clock, persistent entity ID, vehicle owner and save, no duplicate authority. Preserve history and original assets; non-force DIRECT_MAIN.
3. Integrate actual reviewed door mechanism and same-pose original Metal/C++ contact; verify real uninterrupted walking into/from all accessible venues with continuous camera and velocity, current two-sided residency, no load screen/teleport. C3/C4.
4. Install real fixed slots and all approved civilian/fictional game vehicles via existing owner and completed frame evidence, local access/entry/exit, refresh and save, E3/E4. No separate world or visitor-only substitute.
5. B4 actual HP/recovery, C2 actual venue touch/controller, D4 matched required motion and live mapping; complete source assets/materials/animation/sound and physical real-world (game geography) validity.
6. Batch 04 optimize native Swift + C++20 + Metal, offline, original resolution/quality/model precision and scale, A15 iPhone 13 Pro as core, support higher-performance Apple devices, global reliability/Blackbox, 500 MB target planning, lawful IP and release integrity. No IPA/freeze/release before Owner approval; Batch 05 independent final actual-device acceptance with all geometry, control, audio, fidelity and sustained performance gates.

**Final authority:** all seven open gates and subordinate tasks, bugs, source assets, interface maintenance and defects transfer to Batch 04. Batch 03 ends independent development after this document and Issue #22 notification. No further source modification absent new Owner authorization. This is a repository-source/record audit, not exhaustive per-line or real-device revalidation; historical CI refresh and per-member live binding census incomplete as explicitly disclosed. Keep all known evidence and unverified work rather than silently delete or pass it.
