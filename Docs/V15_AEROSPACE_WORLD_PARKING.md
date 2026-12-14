# V15 Batch 03 — expanded-world parked civilian fleet

Owner clarification supersedes the isolated exhibition gameplay direction: normal play starts from the expanded city world. Civilian aircraft, service vehicles and fictional noncombat ships are parked at distinct fixed authored parcels and can be selected locally. The old SceneKit lab/exhibit is retained only as an explicit DEBUG diagnostic; no public menu shortcut or automatic world teleport. No new real-world facility coordinates are authored.

The V15AerospaceParking registry is a portable session foundation, not yet wired to the primary renderer. It accepts only a matching expansion revision and independently admitted cells/slots. The slot manifest describes stable IDs, original asset family, authored model and pedestrian access points, cell membership and game-time refresh delay. Admission must be produced by the expanded-world owner after complete ground, collision, access, model envelope and resource validation, not by the manifest itself. No terrain-only candidate can qualify a slot.

Lifecycle: admitted parked instance -> completed original-model frame -> nearby outdoor pedestrian selection -> exclusive lease -> successful scene ownership handoff -> return/release -> game-time refresh -> new generation -> new render proof. Failed handoff rolls back the lease. World invalidation retires its state. This is a local session; no persistent save migration claimed. The four source families are baggage tractor, civilian airliner, fictional shuttle and fictional cargo ship. No combat systems.

Integration dependencies:
- Batch 01: deliver admitted expanded cells, matching ground/scene collision and explicit fictional parcel placements; no invented survey heights.
- Batch 03: qualify original source mesh envelopes in the primary Metal renderer, bind parked instances to world ownership and publish completed per-slot presentation evidence; expose contextual selection only when local access and render evidence agree.
- Batch 03/02 shared boundary: transfer a single vehicle ownership token to the applicable gameplay controller; no separate player or duplicated vehicle state.
- Keep the fixed placement/refresh logic independent from vehicle dynamics. No primary-world fallback proxies, no remote menu spawning, no IPA.

Regression fixtures are synthetic game coordinates and never represent final placements. Current status: registry and normal-menu removal implemented; actual world placement, native rendering, entry/exit and device validation remain open.

## Batch 01 ↔ Batch 03 coordination

Owner authorized cross-batch coordination. Shared handoff: [GitHub issue #22](https://github.com/Righteous1776/VeilLink-NYC/issues/22). Batch 01 retains terrain and road ownership; Batch 03 consumes verified expansion identifiers, ground/clearance and runtime admission evidence without blocking either lane. The 110-cell terrain, 29-cell native extension and outer-road candidates have verified source checks; composed primary-world activation remains a distinct gate. Parking lifecycle CI 49116204505 passed. Await Batch 01's explicit interface/evidence response in the issue; do not infer delivery or agent receipt merely from issue creation.

## Three-lane integration addendum (Owner clarification)

Issue #22 now covers Batch 01, Batch 02 and Batch 03. Batch 02 retains road/rail physics and the common vehicle ownership, input and state contract. Batch 03 retains its original civilian aerial/fictional space activities, parked-instance presentation, interaction and refresh; it adapts to the shared contract rather than creating a second player authority. Batch 01 supplies qualified expansion revision, cell identity, clearance and runtime admission. Require a single instance identity and player owner across handoffs, current world revision, valid exit state, and input release on transitions. The issue requests each peer's exact implementation paths, commit and CI evidence; no peer acknowledgment is asserted until a reply is present. No change of batch ownership or IPA authorization.

## Peer ACK and source-bound asset handoff

Both peers acknowledged Issue #22. Batch 01's 110-cell composed candidate (artifact 16677677488, CI 49117632662; Swift contract 49117735867) and Batch 02's atomic ownership bridge (b03aadf6, CI 49117517351) are now the shared interfaces. Candidate world revision cc093e551b0d2329d7585f90839763d5a2dedd151bb32c1fae847c714b5b8f25 is not active authority. The three-lane gate measures all four original LOD0 model meshes in the already established schematic game-display frame, checks exact source identity and tests candidate rejection and frame witness identity. See `Tools/CI/measure-v15-parking-envelopes.py`, `NYCV15AerospaceParkingHandoff.swift`, and `.github/workflows/v15-parking-handoff.yml`. The local approach hints are not world coordinates or certified boarding positions. The completed-frame witness is an adapter contract only; actual primary renderer publication and world-qualified slots remain pending. Production parking count remains zero. No change to Batch 01 or 02 source ownership.

## Offline app resource membership

The latest original Metal candidate artifact 16711543698 (CI 49200458421, including the HUD gate) is now staged under `Build/NativeWorld/V15ParkingMetal` by the existing Apple SDK source-check workflow. The independently pinned receipt digest is 76245ff2b0ead2e9db2bc92953f5ee8b871c478f18a26113b9f09380cdb32849; its payload census is 65,352,988 bytes and 197,470 original LOD0 triangles. `Tools/CI/verify-v15-parking-bundle.py` checks receipt identity, every file hash and exact membership both before XcodeGen and inside the actual simulator app. `test-v15-parking-bundle.py` tests six rejection cases against copies of the retained asset candidate. Latest checks: 49200825239 (portable), 49200795301 (Apple SDK); do not claim simulator-app resource verification until the post-build step passes. This does not activate any world slot, add a driving control, change project packaging rules or authorize an IPA.
