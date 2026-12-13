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
