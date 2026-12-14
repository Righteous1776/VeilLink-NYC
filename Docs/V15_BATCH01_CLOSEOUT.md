# V15 Batch 01 implementation closeout ledger (2026-12-14)

Controlling scope: V15_BATCH_PLAN.md revision 03. The nominal 0–20 milestone is not a measured progress percentage. Do not freeze V15 or package an IPA.

| Scope | Evidence and outstanding work |
|---|---|
| Survey and elevation | 110-cell composed candidate, 433 building components, 28 unresolved; terrain/road/contact and expanded reader tests pass. Not full greater-NYC coverage. |
| Native expanded rendering | Expanded Metal test 49211682281 passed. Primary HDR run 49213157017 actually crossed to (0,-1) and completed 881 frames; test failed on exact Prepared 1 vs 2 assertion. Correct that test without waiving movement, retirement or budget. |
| Street overlays | Audit 49214192274 passed. New full-domain original-source compiler realigns paint, furniture, trees and lamps over actual expanded contact, emits candidate meshes, source receipts and estimates. Actual build and runtime combined admission pending. |
| Map/exploration | Do not count a map overlay as default physics; verify all requested map modes and map/native agreement, stable discovery and persistence. |
| Interiors | Existing separate market entrance candidate and original indoor interfaces; verify grade-matched entry/exit and source-backed connected spaces, not only registry. |
| Regional extent | 110-cell district is not the five boroughs or full 3.072 km survey footprint. Regional stitched, classified, playable road and collision publication remains incomplete. |
| Transport and fictional venues | Existing registry/handoff foundation only; require authored offline entrances/geometry, clearance and bounded scene boundary. No parking authority from candidate terrain. |
| Default activation | Preserve original mode until matching render, collision, ownership, overlays and authority are qualified. Device acceptance is Batch 05; no unsupported completion claim. |

This iteration is deliberately an implementation increment, not a 100% closeout. New compiler uses the existing authenticated source algorithms with explicit rectangular cell extent, rather than extending the old square-radius assumption or fabricating positions. Runtime readers remain pinned to older resources until the new producer receipt is independently verified. 


## Fourth terrain-map mode and point elevation

The offline map now has a fourth relief mode. Its bounded 33 by 33 surveyed grid produces at most 2048 true-height triangles, with no vertical exaggeration and no filling missing quads. Orthographic yaw and tilt controls, inverse reference-plane panning, depth-sorted faces and barycentric visible-surface selection use the same map-only geometry. Existing landmarks, routes, transit and player markers are retained as labelled reference overlays, not surveyed building or collision geometry. A separately coalesced point query uses the original local elevation atlas and displays NAVD88 rather than treating the coarse view mesh as source truth. No new geography, assets or runtime network use. Foundation-only regression covers 9375 projection/picking cases. This does not qualify the terrain map as the same active contact surface as the playable world; matching physics and device validation remain open.


## Physical storefront access and map connection

The existing game-assigned market entrance now checks a continuous exterior approach with native ground and walk-footprint probes, rejecting missing samples, mixed legacy/surveyed datum, discontinuity, blocked frontage and a mismatched current actor height. Duplicate resident source memberships must agree on the entire translated portal; changed geometry invalidates discovery cache. Entry keeps the existing dynamic return-anchor preflight and interior ownership protocol. The full offline map receives the same fresh resident discovery markers as the minimap and can navigate to the approach and query its elevation. Map marker is not an access lease. The original legacy surface remains explicitly legacy, not reconstructed surveyed terrain. Regression covers 1152 rotated grade approaches and rejection cases. No additional authored interiors or default world activation claimed. Apple runtime validation still required.


## Regional survey index visualization and source readouts

The existing validated elevation index now owns an immutable signed, sparse, multi-resolution coverage hierarchy. Map overlay queries are bounded to 1024 aggregate blocks, preserve missing tiles, and report actual indexed tile count and bounding extent. The full offline map can toggle coverage and fit that extent; tap elevation measurements identify the exact verified original tile and spacing, including boundary fallback. Stored survey area is not complete dry-land survey, and no playable-world or physics admission is implied. A separate native authority remains necessary. Foundation tests cover signed boundaries, gaps, exact aggregate counts and 7688 viewport requests; CI pending. No new geographic data or IPA.
